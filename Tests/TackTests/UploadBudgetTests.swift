import TackViewer
import Testing

@Test("A frame admits uploads while their estimated GPU time, 0.06 ms each plus 0.021 ms per MB, fits its budget, and always its first")
func uploadBudgetAdmitsWhileTheTimeFits() {
    // A 115 x 256 thumbnail: 117,760 bytes, 0.06 + 0.021 x 0.11776 = 0.0624730 ms. 32 take 1.99913 ms;
    // 33 would take 2.06161.
    var rest = UploadBudget(milliseconds: 2)
    let thumbnails = (1...40).prefix { _ in rest.admits(bytes: 117_760) }.count
    #expect(thumbnails == 32)
    // 10 MB: 0.27 ms. Three take 0.81; a fourth would pass 1.
    var moving = UploadBudget(milliseconds: 1)
    let full = (1...10).prefix { _ in moving.admits(bytes: 10_000_000) }.count
    #expect(full == 3)
    // A 30 MB texture, 0.69 ms, is a frame's first upload even on a 0.5 ms budget.
    var small = UploadBudget(milliseconds: 0.5)
    let first = small.admits(bytes: 30_000_000)
    let second = small.admits(bytes: 117_760)
    #expect(first && !second)
}
