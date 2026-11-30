/*
 * Copyright 2024 LiveKit
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *     http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

import Combine
import LiveKit
import SwiftUI

extension AudioDevice: @unchecked Sendable {}

// This class contains the logic to control behavior of the whole app.
final class AppContext: ObservableObject, @unchecked Sendable {
    private let store: ValueStore<Preferences>

    @Published var videoViewVisible: Bool = true {
        didSet { store.value.videoViewVisible = videoViewVisible }
    }

    @Published var showInformationOverlay: Bool = false {
        didSet { store.value.showInformationOverlay = showInformationOverlay }
    }

    @Published var preferSampleBufferRendering: Bool = false {
        didSet { store.value.preferSampleBufferRendering = preferSampleBufferRendering }
    }

    @Published var videoViewMode: VideoView.LayoutMode = .fit {
        didSet { store.value.videoViewMode = videoViewMode }
    }

    @Published var videoViewMirrored: Bool = false {
        didSet { store.value.videoViewMirrored = videoViewMirrored }
    }

    @Published var videoViewPinchToZoomOptions: VideoView.PinchToZoomOptions = []

    @Published var connectionHistory: Set<ConnectionHistory> = [] {
        didSet { store.value.connectionHistory = connectionHistory }
    }

    @Published var outputDevice: AudioDevice = AudioManager.shared.defaultOutputDevice {
        didSet {
            guard AudioManager.shared.outputDevice.deviceId != outputDevice.deviceId else { return }
            AudioManager.shared.outputDevice = outputDevice
        }
    }

    @Published var inputDevice: AudioDevice = AudioManager.shared.defaultInputDevice {
        didSet {
            guard AudioManager.shared.inputDevice.deviceId != inputDevice.deviceId else { return }
            AudioManager.shared.inputDevice = inputDevice
        }
    }

    #if os(iOS) || os(visionOS) || os(tvOS)
        @Published var preferSpeakerOutput: Bool = true {
            didSet { AudioManager.shared.isSpeakerOutputPreferred = preferSpeakerOutput }
        }
    #endif

    // Debounces the burst of CoreAudio `onDeviceUpdate` callbacks fired during a
    // Bluetooth A2DP -> SCO/HFP profile switch (5-15 callbacks within ~100-200ms).
    // Each callback previously spawned its own `Task { @MainActor }` that
    // independently wrote to `AudioManager.shared.outputDevice` / `inputDevice`,
    // each write reconfiguring LiveKit's audio engine and re-triggering its
    // "call ended" cue. Cancelling and rescheduling this Task handle on every
    // callback collapses the whole burst into a single update ~150ms after the
    // last callback.
    //
    // `nonisolated(unsafe)` is required because this class is
    // `@unchecked Sendable` (not actor-isolated) and CoreAudio delivers
    // `onDeviceUpdate` on a background thread, so the cancel/reschedule happens
    // off the main actor. It is a last-writer-wins operation on a Task handle,
    // which is safe without additional locking.
    nonisolated(unsafe) private var deviceUpdateDebounceTask: Task<Void, Never>?

    public init(store: ValueStore<Preferences>) {
        self.store = store

        videoViewVisible = store.value.videoViewVisible
        showInformationOverlay = store.value.showInformationOverlay
        preferSampleBufferRendering = store.value.preferSampleBufferRendering
        videoViewMode = store.value.videoViewMode
        videoViewMirrored = store.value.videoViewMirrored
        connectionHistory = store.value.connectionHistory

        AudioManager.shared.onDeviceUpdate = { [weak self] _ in
            // Cancel-and-reschedule debounce: collapses the whole Bluetooth SCO
            // callback burst into a single UI update ~150ms after the last callback.
            self?.deviceUpdateDebounceTask?.cancel()
            self?.deviceUpdateDebounceTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(150))
                guard let self, !Task.isCancelled else { return }
                self.outputDevice = AudioManager.shared.outputDevice
                self.inputDevice  = AudioManager.shared.inputDevice
            }
        }
    }

    func cleanup() {
        deviceUpdateDebounceTask?.cancel()
        AudioManager.shared.onDeviceUpdate = nil
    }
}
