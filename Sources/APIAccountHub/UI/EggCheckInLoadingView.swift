import Foundation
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
      if reduceMotion {
        if let posterImage {
          Image(nsImage: posterImage)
            .resizable()
            .scaledToFill()
        } else {
          loadingFallback
        }
      } else if let videoURL = CheckInAnimationResources.url(
        forResource: videoResourceName, withExtension: "mp4"
      ) {
        CheckInVideoPlayer(videoURL: videoURL)
      } else if let posterImage {
        Image(nsImage: posterImage)
          .resizable()
          .scaledToFill()
      } else {
        loadingFallback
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

  private var posterImage: NSImage? {
    guard let url = CheckInAnimationResources.url(
      forResource: posterResourceName, withExtension: "jpg"
    ) else {
      return nil
    }
    return NSImage(contentsOf: url)
  }

  private var loadingFallback: some View {
    Label(status, systemImage: "ellipsis")
      .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

enum CheckInAnimationResources {
  private static let resourceBundleName = "APIAccountHub_APIAccountHub"

  static func url(forResource name: String, withExtension fileExtension: String) -> URL? {
    let resourceDirectories = [Bundle.main.resourceURL, Bundle.main.bundleURL].compactMap { $0 }
    return url(forResource: name, withExtension: fileExtension, searchRoots: resourceDirectories)
      ?? Bundle.main.url(forResource: name, withExtension: fileExtension)
  }

  static func url(forResource name: String, withExtension fileExtension: String, searchRoots: [URL]) -> URL? {
    for directory in searchRoots {
      let bundleURL = directory.appendingPathComponent(resourceBundleName, isDirectory: true)
        .appendingPathExtension("bundle")
      let resourceURL = bundleURL.appendingPathComponent(name).appendingPathExtension(fileExtension)
      if FileManager.default.fileExists(atPath: resourceURL.path) { return resourceURL }
    }
    return nil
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
  let videoURL: URL

  func makeNSView(context: Context) -> AVPlayerView {
    CheckInPlayerView(videoURL: videoURL)
  }

  func updateNSView(_ nsView: AVPlayerView, context: Context) {}

  static func dismantleNSView(_ nsView: AVPlayerView, coordinator: ()) {
    guard let view = nsView as? CheckInPlayerView else { return }
    view.stopPlayback()
  }
}

private final class CheckInPlayerView: AVPlayerView {
  private var playerLooper: AVPlayerLooper?
  private var visibilityObservers: [NSObjectProtocol] = []
  private var occlusionObserver: NSObjectProtocol?

  init(videoURL: URL) {
    super.init(frame: .zero)
    preparePlayback(videoURL: videoURL)
  }

  required init?(coder: NSCoder) {
    super.init(coder: coder)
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

  private func preparePlayback(videoURL: URL) {
    controlsStyle = .none
    videoGravity = .resizeAspectFill

    let queuePlayer = AVQueuePlayer()
    queuePlayer.isMuted = true
    playerLooper = AVPlayerLooper(player: queuePlayer, templateItem: AVPlayerItem(url: videoURL))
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
