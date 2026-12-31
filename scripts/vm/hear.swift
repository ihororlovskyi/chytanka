// Records what the guest plays and tells which text was spoken. Runs inside the VM: the sound never
// reaches the host. The guest agent already has the Screen Recording permission this needs.
import Accelerate
import AVFoundation
import ScreenCaptureKit

struct Failure: Error { let text: String }

final class Recorder: NSObject, SCStreamOutput, SCStreamDelegate {
  private let url: URL
  private var file: AVAudioFile?
  private(set) var failure: Error?

  init(url: URL) { self.url = url }

  func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
    guard type == .audio, let description = buffer.formatDescription else { return }
    do {
      try buffer.withAudioBufferList { list, _ in
        let format = AVAudioFormat(cmAudioFormatDescription: description)
        guard let samples = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: list.unsafePointer) else { return }
        if file == nil {
          file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
            AVSampleRateKey: format.sampleRate, AVNumberOfChannelsKey: format.channelCount],
            commonFormat: format.commonFormat, interleaved: format.isInterleaved)
        }
        try file?.write(from: samples)
      }
    } catch { failure = error }
  }

  func stream(_ stream: SCStream, didStopWithError error: Error) { failure = error }
  func close() { file = nil }
}

/// Records until the marker file appears, or for the given seconds.
func record(to path: String, until marker: String, seconds: Double) async throws {
  let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
  guard let display = content.displays.first else { throw Failure(text: "no display") }
  let configuration = SCStreamConfiguration()
  configuration.capturesAudio = true
  configuration.sampleRate = 16000
  configuration.channelCount = 1
  configuration.width = 2
  configuration.height = 2
  let recorder = Recorder(url: URL(fileURLWithPath: path))
  let stream = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: configuration, delegate: recorder)
  try stream.addStreamOutput(recorder, type: .audio, sampleHandlerQueue: DispatchQueue(label: "audio"))
  try await stream.startCapture()
  FileManager.default.createFile(atPath: path + ".started", contents: nil)
  let end = Date().addingTimeInterval(seconds)
  while Date() < end, !FileManager.default.fileExists(atPath: marker) { try await Task.sleep(nanoseconds: 100_000_000) }
  try await stream.stopCapture()
  recorder.close()
  if let failure = recorder.failure { throw failure }
}

/// 16 kHz mono samples of a sound file.
func samples(of url: URL) throws -> [Float] {
  let file = try AVAudioFile(forReading: url)
  let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
  guard let converter = AVAudioConverter(from: file.processingFormat, to: target),
        let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
        let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: AVAudioFrameCount(Double(file.length) * 16000 / file.processingFormat.sampleRate) + 4096)
  else { throw Failure(text: "cannot read \(url.lastPathComponent)") }
  try file.read(into: input)
  var given = false
  var failure: NSError?
  converter.convert(to: output, error: &failure) { _, status in
    status.pointee = given ? .endOfStream : .haveData
    defer { given = true }
    return given ? nil : input
  }
  if let failure { throw failure }
  return Array(UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength)))
}

/// The same system voice reads the text into a file, without the app under test.
func reference(_ text: String) throws -> [Float] {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent("reference-\(UUID().uuidString).aiff")
  defer { try? FileManager.default.removeItem(at: url) }
  let say = Process()
  say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
  say.arguments = ["-v", "Lesya", "-o", url.path, text]
  try say.run()
  say.waitUntilExit()
  guard say.terminationStatus == 0 else { throw Failure(text: "say failed") }
  return try samples(of: url)
}

let bands = 24

/// The shape of the spectrum, 50 times a second, each frame free of loudness.
func features(_ samples: [Float]) -> [[Float]] {
  let size = 512, step = 320
  let setup = vDSP_DFT_zop_CreateSetup(nil, vDSP_Length(size), .FORWARD)!
  defer { vDSP_DFT_DestroySetup(setup) }
  let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: size, isHalfWindow: false)
  let zeros = [Float](repeating: 0, count: size)
  // Bands from 100 Hz to 7 kHz, wider with the frequency.
  let edges = (0...bands).map { (band: Int) -> Int in
    let hertz: Double = 100 * pow(70, Double(band) / Double(bands))
    return Int(hertz * Double(size) / 16000)
  }
  var result: [[Float]] = []
  var start = 0
  while start + size <= samples.count {
    let frame = vDSP.multiply(Array(samples[start..<start + size]), window)
    var real = zeros, imaginary = zeros
    vDSP_DFT_Execute(setup, frame, zeros, &real, &imaginary)
    var row = (0..<bands).map { band -> Float in
      let range = edges[band]...max(edges[band], edges[band + 1] - 1)
      return log(range.reduce(Float(1e-4)) { $0 + real[$1] * real[$1] + imaginary[$1] * imaginary[$1] })
    }
    let mean = vDSP.mean(row)
    row = row.map { $0 - mean }
    let length = max(sqrt(vDSP.sumOfSquares(row)), 1e-3)
    result.append(row.map { $0 / length })
    start += step
  }
  return result
}

/// Where a busy Mac left the guest without processor time: digital silence that cuts into a loud sound.
/// A pause of the voice fades out instead. The sound goes on in time after such a hole.
func holes(in samples: [Float]) -> [Range<Int>] {
  var result: [Range<Int>] = []
  var start = 0
  while start < samples.count {
    guard samples[start] == 0 else { start += 1; continue }
    var end = start
    while end < samples.count, samples[end] == 0 { end += 1 }
    let loud = { (range: Range<Int>) in samples[range.clamped(to: 0..<samples.count)].contains { abs($0) > 0.01 } }
    if end - start >= 80, end < samples.count, loud(start - 32..<start) || loud(end..<end + 32) { result.append(start..<end) }
    start = end
  }
  return result
}

/// 1 when the recording holds the reference unchanged at some place. Damaged frames are left out, and a place
/// with less than 70 % of whole frames proves nothing.
func likeness(of reference: [[Float]], in recording: [[Float]], whole: [Bool]) -> (score: Float, second: Double, whole: Float) {
  guard !reference.isEmpty, recording.count >= reference.count else { return (0, 0, 0) }
  var best: (Float, Double, Float) = (0, 0, 0)
  for offset in 0...(recording.count - reference.count) {
    var sum: Float = 0, count: Float = 0
    for index in 0..<reference.count where whole[offset + index] {
      sum += vDSP.dot(reference[index], recording[offset + index])
      count += 1
    }
    let part = count / Float(reference.count)
    guard part >= 0.7 else { continue }
    if sum / count > best.0 { best = (sum / count, Double(offset) * 0.02, part) }
  }
  return best
}

func trimmed(_ samples: [Float]) -> [Float] {
  guard let first = samples.firstIndex(where: { abs($0) > 0.01 }), let last = samples.lastIndex(where: { abs($0) > 0.01 }) else { return [] }
  return Array(samples[first...last])
}

let arguments = CommandLine.arguments
do {
  switch arguments.count > 1 ? arguments[1] : "" {
  case "record" where arguments.count == 5:
    try await record(to: arguments[2], until: arguments[3], seconds: Double(arguments[4]) ?? 60)
  case "compare" where arguments.count > 3:
    let recording = try samples(of: URL(fileURLWithPath: arguments[2]))
    let heard = features(recording)
    let damaged = holes(in: recording)
    // A frame is 512 samples long and starts every 320.
    let whole = heard.indices.map { index in !damaged.contains { $0.overlaps(index * 320..<index * 320 + 512) } }
    let level = recording.isEmpty ? 0 : vDSP.rootMeanSquare(recording)
    var lines: [[String: Any]] = []
    for text in arguments[3...] {
      let sound = trimmed(try reference(text))
      let (score, second, part) = likeness(of: features(sound), in: heard, whole: whole)
      lines.append(["text": text, "score": Double(score), "second": second, "whole": Double(part), "length": Double(sound.count) / 16000])
    }
    let result: [String: Any] = ["seconds": Double(recording.count) / 16000, "level": Double(level),
      "lost": Double(damaged.reduce(0) { $0 + $1.count }) / 16000, "matches": lines]
    print(String(decoding: try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys, .prettyPrinted]), as: UTF8.self))
  default:
    throw Failure(text: "commands: record FILE STOP-FILE SECONDS, compare FILE TEXT...")
  }
} catch {
  FileHandle.standardError.write(Data(((error as? Failure)?.text ?? "\(error)").utf8))
  exit(1)
}
