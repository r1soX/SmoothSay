import AudioToolbox
import CoreAudio
import Foundation

/// Temporarily lowers macOS default output volume during voice dictation and restores
/// the exact original volume when recording finishes, cancels, or the app quits.
@MainActor
final class AudioOutputDucker {
    private var savedState: (deviceID: AudioDeviceID, volume: Float32)?

    func duck() {
        guard savedState == nil else { return }
        guard let deviceID = defaultOutputDeviceID(),
              let currentVolume = readVolume(deviceID: deviceID),
              currentVolume > 0.15 else {
            return
        }

        let targetVolume = max(0.08, currentVolume * 0.2)
        if writeVolume(targetVolume, deviceID: deviceID) {
            savedState = (deviceID, currentVolume)
        }
    }

    func restore() {
        guard let saved = savedState else { return }
        savedState = nil
        _ = writeVolume(saved.volume, deviceID: saved.deviceID)
    }

    private func defaultOutputDeviceID() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID: AudioDeviceID = 0
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        return (status == noErr && deviceID != 0) ? deviceID : nil
    }

    private func readVolume(deviceID: AudioDeviceID) -> Float32? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &address) else { return nil }
        var volume: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &volume)
        return status == noErr ? volume : nil
    }

    private func writeVolume(_ volume: Float32, deviceID: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var isSettable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(deviceID, &address, &isSettable) == noErr,
              isSettable.boolValue else {
            return false
        }
        var mutableVolume = min(max(volume, 0), 1)
        let size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectSetPropertyData(deviceID, &address, 0, nil, size, &mutableVolume) == noErr
    }
}
