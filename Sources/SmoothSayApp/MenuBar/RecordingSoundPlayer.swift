import AppKit

/// Plays subtle native macOS sound cues when dictation recording starts or stops.
@MainActor
enum RecordingSoundPlayer {
    private static let cueVolume: Float = 0.35

    static func playStart() {
        playSystemSound(named: "Tink")
    }

    static func playStop() {
        playSystemSound(named: "Pop")
    }

    private static func playSystemSound(named name: String) {
        guard let sound = NSSound(named: NSSound.Name(name))?.copy() as? NSSound else {
            return
        }
        sound.volume = cueVolume
        sound.play()
    }
}
