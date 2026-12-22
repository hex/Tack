import Darwin
import TackBench
import TackCore
import TackViewer
import Metal
import Testing

@Test("A window can need as many full levels at once as 922 x 2054 images it shows just above half size, however many columns the board has")
func fullLevelsFollowTheWindowsPixels() {
    // Images 922 x 2054 need their full level above 1024 / 2054 device pixels per image pixel, where a
    // window shows 2054 / 1024 image pixels per device pixel. Cells are 1002 apart across, and 2211
    // down: a 77-pixel label band, the image, the 80-pixel gap.
    // 3600 x 2260: (7221.1 + 922) / 1002 = 8.13, 9 columns; (4533.2 + 2054) / 2211 = 2.98, 3 rows.
    #expect(DetailCap.levels(windowWidth: 3600, height: 2260) == 27)
    // 7680 x 3240: (15405.0 + 922) / 1002 = 16.29, 17 columns; (6499.0 + 2054) / 2211 = 3.87, 4 rows.
    #expect(DetailCap.levels(windowWidth: 7680, height: 3240) == 68)
    // 3000 x 2300, a smaller window: (6017.6 + 922) / 1002 = 6.93, 7 columns; (4613.5 + 2054) / 2211
    // = 3.02, 4 rows: one more level than 3600 x 2260.
    #expect(DetailCap.levels(windowWidth: 3000, height: 2300) == 28)
}

@Test("The process's budget adds the measured base and driver memory, the process's own memory, a thumbnail and a label per panel, five drawables per window at its own size, the pool's full levels charged with their staged pixels, and a decoded image per decode thread")
func budgetAddsTheWorkingSet() {
    // Scenario e on the built-in display: three 300-panel boards in 3600 x 2260 windows, with the sizes
    // Metal reported and the 4 decode threads common to all five runs.
    let window = MemoryBudget.Window(width: 3600, height: 2260, drawable: 34_144_256)
    let budget = MemoryBudget(
        windows: [window, window, window], panels: 900, levelTexture: 11_638_656, levelStaging: 7_575_152,
        thumbnail: 176_768, decodeThreads: 4)
    // 27 levels x (11,638,656 + 7,575,152).
    #expect(budget.pool == 518_772_816)
    // 36,570,048 + 369,098,752 + 900 x 64,881 + 900 x 176,768 + 900 x 180,736 + 15 x 34,144,256
    // + 518,772,816 + 4 x 7,575,152: 36,570,048 + 369,098,752 + 58,392,900 + 159,091,200 + 162,662,400
    // + 512,163,840 + 518,772,816 + 30,300,608.
    #expect(budget.total == 1_847_052_564)
}

@Test("Each window's drawables are priced at its own size, and the pool at the most levels any window needs")
func drawablesArePricedPerWindow() {
    // Drawables at 4 bytes a pixel: 3600 x 2260 is 32,544,000 B and 3000 x 2300 is 27,600,000 B.
    let wide = MemoryBudget.Window(width: 3600, height: 2260, drawable: 32_544_000)
    let tall = MemoryBudget.Window(width: 3000, height: 2300, drawable: 27_600_000)
    let budget = MemoryBudget(
        windows: [wide, wide, tall], panels: 900, levelTexture: 11_638_656, levelStaging: 7_575_152,
        thumbnail: 176_768, decodeThreads: 10)
    // 3000 x 2300 needs 28 levels, 3600 x 2260 27.
    #expect(budget.levels == 28)
    // 5 x 32,544,000 + 5 x 32,544,000 + 5 x 27,600,000 = 162,720,000 + 162,720,000 + 138,000,000.
    #expect(budget.drawables == 463_440_000)
}

@Test("Rendering frames into a window's drawables while uploading thumbnails grows the process's footprint by no more than the budget prices for that work")
func gpuWorkStaysWithinItsBudget() async throws {
    // The work runs in a process of its own: tests run in parallel, and another test's allocations in
    // this process would count as the work's growth.
    let result = try await #require(processExitsWith: .success, observing: [\.standardOutputContent]) {
        let (growth, priced) = try gpuWorkGrowth()
        print("growth \(growth) priced \(priced)")
    }
    let output = String(decoding: result.standardOutputContent, as: UTF8.self)
    // The child's last line: "growth <bytes> priced <bytes>".
    let fields = output.split(separator: "\n").last.map { $0.split(separator: " ") } ?? []
    try #require(
        fields.count == 4 && fields[0] == "growth" && fields[2] == "priced",
        "the work printed \(output.debugDescription), not growth and priced")
    let growth = try #require(Int(fields[1]), "the work printed \(output.debugDescription)")
    let priced = try #require(Int(fields[3]), "the work printed \(output.debugDescription)")
    #expect(growth <= priced, "footprint grew \(growth) B; the budget prices \(priced) B")
}

/// A step of the GPU work that Metal refused.
private struct GPUWorkRefused: Error {
    let step: String
}

/// Renders frames into one window's drawables while uploading 600 thumbnails, as the app does, and
/// returns how much the process's footprint grew and what the budget prices for that work.
private func gpuWorkGrowth() throws -> (growth: Int, priced: Int) {
    // No other work in this process uses Metal, so the driver's working memory starts here too.
    let before = physicalFootprint()
    guard let device = MTLCreateSystemDefaultDevice() else { throw GPUWorkRefused(step: "device") }
    guard let queue = device.makeCommandQueue() else { throw GPUWorkRefused(step: "command queue") }
    // One 3600 x 2260 window, scenario e's size, in the drawable and texture formats of GPU.swift, and
    // thumbnails of DetailCap.image, 922 x 2054 at 256 pixels tall: 115 x 256.
    let drawable = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: .bgra8Unorm_srgb, width: 3600, height: 2260, mipmapped: false)
    drawable.storageMode = .private
    drawable.usage = .renderTarget
    let thumbnail = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: .rgba8Unorm_srgb, width: 115, height: 256, mipmapped: true)
    thumbnail.storageMode = .private
    thumbnail.usage = .shaderRead
    let drawables = try (0..<MemoryBudget.drawablesPerWindow).map { _ in
        guard let texture = device.makeTexture(descriptor: drawable) else { throw GPUWorkRefused(step: "drawable") }
        return texture
    }
    let pixels = [UInt8](repeating: 0x80, count: 115 * 256 * 4)
    var thumbnails: [any MTLTexture] = []
    // 600 thumbnails, 30 a frame, each as the app uploads one: its pixels in a shared buffer of their
    // own, copied and mipmapped by a blit pass in the frame's command buffer ahead of its render pass.
    for frame in 0..<20 {
        guard let commandBuffer = queue.makeCommandBuffer(), let blit = commandBuffer.makeBlitCommandEncoder() else {
            throw GPUWorkRefused(step: "blit pass")
        }
        for _ in 0..<30 {
            guard let staging = device.makeBuffer(bytes: pixels, length: pixels.count, options: .storageModeShared),
                  let texture = device.makeTexture(descriptor: thumbnail)
            else { throw GPUWorkRefused(step: "thumbnail") }
            blit.copy(
                from: staging, sourceOffset: 0, sourceBytesPerRow: 115 * 4, sourceBytesPerImage: 0,
                sourceSize: MTLSize(width: 115, height: 256, depth: 1), to: texture, destinationSlice: 0,
                destinationLevel: 0, destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
            blit.generateMipmaps(for: texture)
            thumbnails.append(texture)
        }
        blit.endEncoding()
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawables[frame % drawables.count]
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        guard let render = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { throw GPUWorkRefused(step: "render pass") }
        render.endEncoding()
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        guard commandBuffer.status == .completed else { throw GPUWorkRefused(step: "frame \(frame): \(String(describing: commandBuffer.error))") }
    }
    let growth = physicalFootprint() - before
    let budget = MemoryBudget(
        windows: [.init(width: 3600, height: 2260, drawable: device.heapTextureSizeAndAlign(descriptor: drawable).size)],
        panels: thumbnails.count, levelTexture: 0, levelStaging: 0,
        thumbnail: device.heapTextureSizeAndAlign(descriptor: thumbnail).size, decodeThreads: 0)
    // The work draws no labels and holds no panels' own memory, so those terms go. The base stays for
    // the device and queue this test creates; the driver, drawables and thumbnails price the rest.
    return (growth, budget.total - budget.labels - budget.panelMemory)
}

/// The process's physical footprint, the figure `footprint` reads from outside it.
private func physicalFootprint() -> Int {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    precondition(result == KERN_SUCCESS, "task_info failed: \(result)")
    return Int(info.phys_footprint)
}
