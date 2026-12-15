import AVKit
import SwiftUI

struct EggCheckInLoadingView: View {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    Group {
      if reduceMotion,
        let url = Bundle.main.url(forResource: "egg-handoff-loading-poster", withExtension: "jpg")
          ?? Bundle.module.url(forResource: "egg-handoff-loading-poster", withExtension: "jpg"),
        let image = NSImage(contentsOf: url)
      {
        Image(nsImage: image)
          .resizable()
          .scaledToFill()
      } else if reduceMotion {
        Label("正在交接鸡蛋…", systemImage: "ellipsis")
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        EggCheckInVideoPlayer()
      }
    }
    .overlay(alignment: .bottomLeading) {
      VStack(alignment: .leading, spacing: 2) {
        Text("一代人有一代人的领鸡蛋方式")
          .font(.caption.weight(.semibold))
        Text("正在交接鸡蛋…")
          .font(.caption2)
      }
      .padding(.horizontal, 9)
      .padding(.vertical, 6)
      .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
      .padding(8)
    }
    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("正在签到。一代人有一代人的领鸡蛋方式。老年人领取鸡蛋动画")
  }
}

private struct EggCheckInVideoPlayer: NSViewRepresentable {
  func makeNSView(context: Context) -> AVPlayerView {
    EggCheckInPlayerView()
  }

  func updateNSView(_ nsView: AVPlayerView, context: Context) {}

  static func dismantleNSView(_ nsView: AVPlayerView, coordinator: ()) {
    guard let view = nsView as? EggCheckInPlayerView else { return }
    view.stopPlayback()
  }
}

private final class EggCheckInPlayerView: AVPlayerView {
  private var playerLooper: AVPlayerLooper?
  private var visibilityObservers: [NSObjectProtocol] = []
  private var occlusionObserver: NSObjectProtocol?

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    preparePlayback()
  }

  required init?(coder: NSCoder) {
    super.init(coder: coder)
    preparePlayback()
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
      Task { @MainActor in
        self?.synchronizePlaybackVisibility()
      }
    }
    visibilityObservers = [
      NotificationCenter.default.addObserver(
        forName: NSApplication.didResignActiveNotification,
        object: NSApp,
        queue: .main
      ) { [weak self] _ in
        Task { @MainActor in
          self?.synchronizePlaybackVisibility()
        }
      },
      NotificationCenter.default.addObserver(
        forName: NSApplication.didBecomeActiveNotification,
        object: NSApp,
        queue: .main
      ) { [weak self] _ in
        Task { @MainActor in
          self?.synchronizePlaybackVisibility()
        }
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

  private func preparePlayback() {
    controlsStyle = .none
    videoGravity = .resizeAspectFill

    guard let url = Bundle.main.url(forResource: "egg-handoff-loading", withExtension: "mp4")
      ?? Bundle.module.url(forResource: "egg-handoff-loading", withExtension: "mp4")
    else {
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
