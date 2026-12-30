//
//  BackgroundAudioManager.swift
//  Ksign
//
//  Created by Nagata Asami on 10/10/25.
//

import AVFoundation

class BackgroundAudioManager {
    static let shared = BackgroundAudioManager()
    private let _engine = AVAudioEngine()
    
    enum User: Hashable { case install(UUID), download }
    /// Several installations and downloads can happen at the same time. The audio runs until all are done.
    private var _users: Set<User> = []

    private init() {}

    func start(for user: User) {
        guard OptionsManager.shared.options.backgroundAudio else { return }
        _users.insert(user)
        guard !_engine.isRunning else { return }
        do {
            let session = AVAudioSession.sharedInstance()

            try session.setCategory(.playback, options: [.mixWithOthers])
            try session.setActive(true)
            let silence = AVAudioSourceNode { _, _, frameCount, audioBufferList -> OSStatus in
                let ablPointer = UnsafeMutableAudioBufferListPointer(audioBufferList)
                for buffer in ablPointer {
                    memset(buffer.mData, 0, Int(buffer.mDataByteSize))
                }
                return noErr
            }

            _engine.attach(silence)
            _engine.connect(silence, to: _engine.mainMixerNode, format: nil)
            try _engine.start()
        } catch {
            print("failed to start engine:", error)
        }
    }

    func stop(for user: User) {
        guard _users.remove(user) != nil, _users.isEmpty else { return }
        _engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false)
    }
}
