// Copyright 2026 Google LLC

import AVFoundation
import Foundation
import QuartzCore

public final class EmulationLoop: @unchecked Sendable {
  private let core: LREmulatorCore
  private let lock = NSLock()
  private var thread: Thread?
  private var running = false
  private var paused = false
  private var multiplier = 1
  private let pacer: LRFramePacer
  public var onTick: (@Sendable (_ framesRun: Int) -> Void)?

  public init(core: LREmulatorCore) {
    self.core = core
    pacer = LRFramePacer(coreFPS: core.framesPerSecond)
  }

  public var isPaused: Bool { lock.withLock { paused } }

  public func start() {
    lock.withLock {
      guard !running else { return }
      running = true
      paused = false
      let t = Thread { [weak self] in self?.run() }
      t.name = "Delta Emulation"
      t.qualityOfService = .userInteractive
      thread = t
      t.start()
    }
  }

  public func stop() {
    lock.withLock { running = false }
    let deadline = Date().addingTimeInterval(1)
    while lock.withLock({ thread != nil }) && Date() < deadline {
      Thread.sleep(forTimeInterval: 0.002)
    }
  }

  public func setPaused(_ value: Bool) {
    lock.withLock { paused = value }
  }

  public func setSpeedMultiplier(_ value: Int) {
    lock.withLock { multiplier = max(1, min(8, value)) }
  }

  private func run() {
    var last = CACurrentMediaTime()
    let period = 1.0 / max(core.framesPerSecond, 1)
    while true {
      let (keepRunning, isPaused, speed) = lock.withLock { (running, paused, multiplier) }
      guard keepRunning else { break }
      let now = CACurrentMediaTime()
      let elapsed = now - last
      last = now
      if isPaused || core.shutdownRequested {
        pacer.reset()
        Thread.sleep(forTimeInterval: 0.016)
        continue
      }
      if pacer.speedMultiplier != speed {
        pacer.speedMultiplier = speed
      }
      let frames = pacer.frames(forElapsed: elapsed)
      if frames > 0 {
        core.runFrames(frames, fastForward: speed > 1)
        onTick?(frames)
      }
      let spent = CACurrentMediaTime() - now
      let sleep = max(0.001, period / Double(max(speed, 1)) - spent)
      Thread.sleep(forTimeInterval: min(sleep, period))
    }
    lock.withLock { thread = nil }
  }
}

public final class AudioOutput: @unchecked Sendable {
  private let core: LREmulatorCore
  private let engine = AVAudioEngine()
  private var sourceNode: AVAudioSourceNode?
  private var observers: [NSObjectProtocol] = []

  public init(core: LREmulatorCore) {
    self.core = core
  }

  public func start() {
    let session = AVAudioSession.sharedInstance()
    try? session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
    // Without this, an active audio session suppresses Taptic Engine feedback
    // (UIFeedbackGenerator / CoreHaptics) for the on-screen buttons.
    try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
    try? session.setPreferredSampleRate(48_000)
    try? session.setPreferredIOBufferDuration(0.005)
    try? session.setActive(true)
    let rate = session.sampleRate > 0 ? session.sampleRate : 48_000
    guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2) else {
      return
    }
    let core = self.core
    let node = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList in
      let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
      guard buffers.count >= 2,
        let left = buffers[0].mData?.assumingMemoryBound(to: Float.self),
        let right = buffers[1].mData?.assumingMemoryBound(to: Float.self)
      else {
        for buffer in buffers {
          if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
        }
        return noErr
      }
      _ = core.renderAudio(left: left, right: right, frames: Int(frameCount), outputRate: rate)
      return noErr
    }
    engine.attach(node)
    engine.connect(node, to: engine.mainMixerNode, format: format)
    sourceNode = node
    engine.prepare()
    try? engine.start()
    Task { @MainActor in Haptics.shared.prepare() }

    observers.append(
      NotificationCenter.default.addObserver(
        forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
      ) { [weak self] note in
        guard let self,
          let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
          AVAudioSession.InterruptionType(rawValue: raw) == .ended
        else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        try? self.engine.start()
      })
  }

  public func stop() {
    observers.forEach(NotificationCenter.default.removeObserver)
    observers.removeAll()
    engine.stop()
    if let node = sourceNode {
      engine.detach(node)
    }
    sourceNode = nil
  }
}
