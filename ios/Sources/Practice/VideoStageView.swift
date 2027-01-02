import AVKit
import SwiftUI

/// Native AVPlayerViewController wrapper sharing PracticeViewModel's existing AVPlayer,
/// supporting inline 16:9 playback and automatic / manual Picture-in-Picture (PiP).
struct VideoStagePlayerView: UIViewControllerRepresentable {
    let player: AVPlayer
    @Binding var isPiPActive: Bool
    var onControllerReady: ((AVPlayerViewController) -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(isPiPActive: $isPiPActive)
    }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.showsPlaybackControls = true
        controller.allowsPictureInPicturePlayback = true
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        controller.updatesNowPlayingInfoCenter = false
        controller.videoGravity = .resizeAspect
        controller.delegate = context.coordinator
        controller.view.backgroundColor = .black
        onControllerReady?(controller)
        return controller
    }

    func updateUIViewController(_ uiViewController: AVPlayerViewController, context: Context) {
        if uiViewController.player !== player {
            uiViewController.player = player
        }
    }

    final class Coordinator: NSObject, AVPlayerViewControllerDelegate {
        @Binding var isPiPActive: Bool

        init(isPiPActive: Binding<Bool>) {
            _isPiPActive = isPiPActive
        }

        func playerViewControllerWillStartPictureInPicture(_ playerViewController: AVPlayerViewController) {
            isPiPActive = true
        }

        func playerViewControllerDidStopPictureInPicture(_ playerViewController: AVPlayerViewController) {
            isPiPActive = false
        }

        func playerViewController(_ playerViewController: AVPlayerViewController, restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
            isPiPActive = false
            completionHandler(true)
        }
    }
}

/// Framed 16:9 Video Stage with PiP indicator & clean integration inside PracticeView
struct VideoStageCard: View {
    let player: AVPlayer
    @State private var isPiPActive = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            VideoStagePlayerView(player: player, isPiPActive: $isPiPActive)
                .aspectRatio(16 / 9, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(Brand.cardLine, lineWidth: 0.75)
                )
                .shadow(color: Brand.cardShadow, radius: 14, y: 5)

            if isPiPActive {
                HStack(spacing: 5) {
                    Image(systemName: "pip.fill").font(.system(size: 10, weight: .bold))
                    Text("画中画播放中").font(.system(size: 10, weight: .bold))
                }
                .foregroundStyle(Brand.onPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Brand.cyan.opacity(0.92), in: Capsule())
                .padding(10)
            }
        }
    }
}
