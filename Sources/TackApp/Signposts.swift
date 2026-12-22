import os

/// Signposts for Instruments, in its Points of Interest track: an interval for each frame's
/// encoding, each batch of uploads and each image or label made, so a slow frame in a trace shows
/// what the app was doing; and events for bench mode's path and the display link pausing and
/// resuming, each with its media-clock time, to line a trace up with the bench log.
let signposter = OSSignposter(subsystem: "com.hexul.tack", category: .pointsOfInterest)
