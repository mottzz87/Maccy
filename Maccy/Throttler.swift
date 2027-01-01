import Foundation

// Based on https://www.craftappco.com/blog/2018/5/30/simple-throttling-in-swift.
class Throttler {
  var minimumDelay: TimeInterval

  private var workItem: DispatchWorkItem = DispatchWorkItem(block: {})
  private var previousRun: Date = Date.distantPast
  private let queue: DispatchQueue

  init(minimumDelay: TimeInterval, queue: DispatchQueue = DispatchQueue.main) {
    self.minimumDelay = minimumDelay
    self.queue = queue
  }

  func throttle(_ block: @escaping () -> Void) {
    // Cancel any existing work item if it has not yet executed
    cancel()

    // Re-assign workItem with the new block task,
    // resetting the previousRun time when it executes
    workItem = DispatchWorkItem { [weak self] in
      self?.previousRun = Date()
      block()
    }

    // Execute immediately when the previous run is at least `minimumDelay`
    // ago; otherwise wait out only the remainder. (The old check compared
    // `timeIntervalSinceNow` — always negative for a past date — against the
    // delay, so every search keystroke waited the full delay: T-1224.)
    let elapsed = -previousRun.timeIntervalSinceNow
    let delay = elapsed >= minimumDelay ? 0 : minimumDelay - elapsed
    queue.asyncAfter(deadline: .now() + Double(delay), execute: workItem)
  }

  func cancel() {
    workItem.cancel()
  }
}
