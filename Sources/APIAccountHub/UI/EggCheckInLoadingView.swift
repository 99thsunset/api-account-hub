import AVKit
import SwiftUI

struct CheckInLoadingAnimationView: View {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  let videoResourceName: String
  let posterResourceName: String
  let title: String
  let status: String
  let accessibilityLabel: String

  var body: some View {
    Group {
      if reduceMotion,
        let url = Bundle.module.url(forResource: posterResourceName, withExtension: "jpg"),
        let image = NSImage(contentsOf: url)
      {
        Image(nsImage: image)
          .resizable()
          .scaledToFill()
      } else if reduceMotion {
        Label(status, systemImage: "ellipsis")
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        CheckInVideoPlayer(videoResourceName: videoResourceName)
      }
    }
    .overlay(alignment: .bottomLeading) {
      VStack(alignment: .leading, spacing: 2) {
        Text(title)
          .font(.caption.weight(.semibold))
        Text(status)
          .font(.caption2)
      }
      .padding(.horizontal, 9)
      .padding(.vertical, 6)
      .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
      .padding(8)
    }
    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(accessibilityLabel)
  }
}

struct EggCheckInLoadingView: View {
  var body: some View {
    CheckInLoadingAnimationView(
      videoResourceName: "egg-handoff-loading",
      posterResourceName: "egg-handoff-loading-poster",
      title: "一代人有一代人的领鸡蛋方式",
      status: "正在交接鸡蛋…",
      accessibilityLabel: "正在签到。一代人有一代人的领鸡蛋方式。老年人领取鸡蛋动画"
    )
  }
}

private struct CheckInVideoPlayer: NSViewRepresentable {
  let videoResourceName: String

  func makeNSView(context: Context) -> AVPlayerView {
    CheckInPlayerView(videoResourceName: videoResourceName)
  }

  func updateNSView(_ nsView: AVPlayerView, context: Context) {}

  static func dismantleNSView(_ nsView: AVPlayerView, coordinator: ()) {
    guard let view = nsView as? CheckInPlayerView else { return }
    view.stopPlayback()
  }
}

private final class CheckInPlayerView: AVPlayerView {
  private let videoResourceName: String
  private var playerLooper: AVPlayerLooper?
  private var visibilityObservers: [NSObjectProtocol] = []
  private var occlusionObserver: NSObjectProtocol?

  init(videoResourceName: String) {
    self.videoResourceName = videoResourceName
    super.init(frame: .zero)
    preparePlayback(videoResourceName: videoResourceName)
  }

  required init?(coder: NSCoder) {
    videoResourceName = "egg-handoff-loading"
    super.init(coder: coder)
    preparePlayback(videoResourceName: videoResourceName)
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    removeVisibilityObservers()

    guard let window else {
      player?.pause()
      return
    }

    occlusionObserver = NotificationCenter.default.addObserver(
      forName: NSWindow.didChangeOcclusionStateNotification,
      object: window,
      queue: .main
    ) { [weak self] _ in
      Task { @MainActor in self?.synchronizePlaybackVisibility() }
    }
    visibilityObservers = [
      NotificationCenter.default.addObserver(
        forName: NSApplication.didResignActiveNotification,
        object: NSApp,
        queue: .main
      ) { [weak self] _ in
        Task { @MainActor in self?.synchronizePlaybackVisibility() }
      },
      NotificationCenter.default.addObserver(
        forName: NSApplication.didBecomeActiveNotification,
        object: NSApp,
        queue: .main
      ) { [weak self] _ in
        Task { @MainActor in self?.synchronizePlaybackVisibility() }
      },
    ]
    synchronizePlaybackVisibility()
  }

  func stopPlayback() {
    player?.pause()
    playerLooper?.disableLooping()
    playerLooper = nil
    player = nil
    removeVisibilityObservers()
  }

  private func preparePlayback(videoResourceName: String) {
    controlsStyle = .none
    videoGravity = .resizeAspectFill

    guard let url = Bundle.module.url(forResource: videoResourceName, withExtension: "mp4") else {
      return
    }

    let queuePlayer = AVQueuePlayer()
    queuePlayer.isMuted = true
    playerLooper = AVPlayerLooper(player: queuePlayer, templateItem: AVPlayerItem(url: url))
    player = queuePlayer
    queuePlayer.play()
  }

  private func synchronizePlaybackVisibility() {
    guard let window,
      window.isVisible,
      window.occlusionState.contains(.visible),
      NSApp.isActive
    else {
      player?.pause()
      return
    }
    player?.play()
  }

  private func removeVisibilityObservers() {
    if let occlusionObserver {
      NotificationCenter.default.removeObserver(occlusionObserver)
      self.occlusionObserver = nil
    }
    visibilityObservers.forEach(NotificationCenter.default.removeObserver)
    visibilityObservers.removeAll()
  }
}
