import AppKit
import Foundation
import SmoothSayCore

extension AppViewModel {
    func toggleMeetingRecording() {
        if isRecordingMeeting {
            Task { @MainActor [weak self] in
                await self?.stopMeetingRecording()
            }
        } else {
            Task { @MainActor [weak self] in
                await self?.startMeetingRecording()
            }
        }
    }

    func startMeetingRecording() async {
        guard !isRecordingMeeting else { return }
        meetingError = nil

        if !permissions.microphoneAuthorized {
            await resolveMicrophonePermission()
            guard permissions.microphoneAuthorized else {
                meetingError = uiLanguage.localized(
                    "Для записи созвона нужен доступ к микрофону.",
                    "Microphone permission is required to record meetings."
                )
                return
            }
        }

        do {
            try await meetingRecorder.start(includeSystemAudio: meetingIncludeSystemAudio)
            isRecordingMeeting = true
            meetingStartedAt = meetingRecorder.startedAt
            meetingCapturedSystemAudio = meetingRecorder.capturedSystemAudio
        } catch {
            meetingError = error.localizedDescription
        }
    }

    func stopMeetingRecording() async {
        guard isRecordingMeeting else { return }
        meetingError = nil
        do {
            let result = try await meetingRecorder.stopAndSaveMeeting()
            isRecordingMeeting = false
            meetingStartedAt = nil
            enqueueMeetingRecording(result)
            selectedTab = .filesAndVideo
        } catch {
            isRecordingMeeting = false
            meetingStartedAt = nil
            meetingError = error.localizedDescription
        }
    }

    func openScreenRecordingSettings() {
        if let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        ) {
            NSWorkspace.shared.open(url)
        }
    }

    func chooseWatchFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            watchFolderPath = url.path
            watchFolderEnabled = true
        }
    }

    func clearWatchFolder() {
        watchFolderEnabled = false
        watchFolderPath = nil
    }

    func syncWatchFolderMonitor() {
        guard watchFolderEnabled,
              let path = watchFolderPath,
              !path.isEmpty,
              FileManager.default.fileExists(atPath: path) else {
            watchFolderMonitor.stop()
            return
        }

        let folderURL = URL(fileURLWithPath: path, isDirectory: true)
        let exportFormat = watchFolderExportFormat
        watchFolderMonitor.start(folderURL: folderURL, outputFormat: exportFormat) { [weak self] newFileURL in
            self?.enqueueWatchFolderFile(newFileURL, outputFormat: exportFormat)
        }
    }

    private func enqueueWatchFolderFile(_ url: URL, outputFormat: TranscriptExportFormat) {
        let item = FileTranscriptionItem(url: url, autoExportFormat: outputFormat)
        fileQueue.append(item)
        if selectedFileItemID == nil {
            selectedFileItemID = item.id
        }
        startFileQueueIfNeeded()
    }
}
