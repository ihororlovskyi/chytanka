import Foundation

/// One reading: sentences arrive in order, each is prepared (synthesized) one at a time ahead of
/// playback, and played once in the same order without overlap. When the next sentence is not
/// ready yet, playback waits for it. Cancelling the calling task stops preparation and playback;
/// results that arrive afterwards are dropped.
public enum ReadingPipeline {
  public static func run<Prepared: Sendable>(
    _ sentences: AsyncThrowingStream<String, Error>,
    prepare: @escaping @Sendable (String) async throws -> Prepared,
    play: @escaping @Sendable (Prepared) async throws -> Void
  ) async throws {
    let (ready, readyContinuation) = AsyncThrowingStream<Prepared, Error>.makeStream()
    let producer = Task {
      do {
        for try await sentence in sentences {
          let prepared = try await prepare(sentence)
          try Task.checkCancellation()
          readyContinuation.yield(prepared)
        }
        readyContinuation.finish()
      } catch {
        readyContinuation.finish(throwing: error)
      }
    }
    defer { producer.cancel() }
    try await withTaskCancellationHandler {
      for try await prepared in ready {
        try Task.checkCancellation()
        try await play(prepared)
      }
    } onCancel: {
      producer.cancel()
    }
  }
}
