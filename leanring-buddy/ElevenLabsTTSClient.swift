//
//  ElevenLabsTTSClient.swift
//  leanring-buddy
//
//  Speaks an answer one segment at a time through the Worker's /tts route.
//  Speech for several segments is requested at once, and the audio is played
//  back strictly in the order the segments were enqueued, so the caller can
//  act (draw, show text) at the moment each segment starts being heard.
//

import AVFoundation
import Foundation

/// A segment's speech could not be fetched or played. The queue stops at the
/// failure, so nothing after it is spoken.
nonisolated struct SpeechQueueFailure: LocalizedError {
    let failedSegmentIndex: Int
    let numberOfEarlierSegmentsThatStartedPlaying: Int
    let underlyingError: Error

    var errorDescription: String? {
        "Speech for segment \(failedSegmentIndex + 1) of the answer failed after "
            + "\(numberOfEarlierSegmentsThatStartedPlaying) earlier segment(s) had started playing: "
            + underlyingError.localizedDescription
    }
}

@MainActor
final class ElevenLabsTTSClient: NSObject {
    private let proxyURL: URL
    private let session: URLSession

    /// A speech request returns in a fraction of the time its sentence takes
    /// to play, so two at a time keep the next segment's audio ready without
    /// sending a long answer's requests to the speech provider all at once,
    /// where its per-account concurrency limit would reject some of them.
    private static let maximumConcurrentSpeechRequests = 2

    private var speechQueue = OrderedSpeechQueue(
        maximumConcurrentSpeechRequests: ElevenLabsTTSClient.maximumConcurrentSpeechRequests
    )
    private var speechRequestTasksBySegmentIndex: [Int: Task<Void, Never>] = [:]
    private var playbackStartedHandlersBySegmentIndex: [Int: () -> Void] = [:]

    /// The segment being heard right now. The player is kept alive here so the
    /// audio plays to its end.
    private var playingSegment: (segmentIndex: Int, audioPlayer: AVAudioPlayer)?

    /// Ends when the current queue finishes or fails, which is what
    /// `waitUntilSpeechQueueFinishes()` waits for. A stream is used because it
    /// keeps an outcome that arrives before anyone waits, and it stops waiting
    /// when the waiting task is cancelled.
    private var speechQueueOutcome = AsyncThrowingStream<Never, Error>.makeStream()

    init(proxyURL: String) {
        self.proxyURL = URL(string: proxyURL)!

        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 60
        self.session = URLSession(configuration: configuration)
    }

    /// Adds a segment to the end of the queue and starts fetching its speech.
    /// `onPlaybackStarted` runs at the moment the segment's audio starts
    /// playing, which is after every earlier segment has finished.
    func enqueueSpeechSegment(text: String, onPlaybackStarted: @escaping () -> Void) {
        guard let enqueuedSegment = speechQueue.enqueueSegment(text: text) else { return }

        playbackStartedHandlersBySegmentIndex[enqueuedSegment.segmentIndex] = onPlaybackStarted
        perform(enqueuedSegment.effects)
    }

    /// Declares that the answer has no more segments, so the queue is finished
    /// once the segments it already holds have played.
    func finishEnqueueingSpeechSegments() {
        speechQueue.finishEnqueueing()
        finishSpeechQueueOutcomeIfQueueIsFinished()
    }

    /// Returns once every segment has played to its end after
    /// `finishEnqueueingSpeechSegments()`. Throws `SpeechQueueFailure` when a
    /// segment's speech fails, and `CancellationError` when playback is
    /// stopped or the waiting task is cancelled.
    func waitUntilSpeechQueueFinishes() async throws {
        for try await _ in speechQueueOutcome.stream {}
        // The loop also ends without throwing when the waiting task is cancelled.
        try Task.checkCancellation()
    }

    /// True while any enqueued segment has not finished playing, including
    /// segments still waiting for their audio.
    var isPlaying: Bool {
        speechQueue.hasUnfinishedSegments
    }

    /// Stops the audio immediately, drops every queued segment and cancels
    /// the speech requests still in flight.
    func stopPlayback() {
        speechQueue.stop()
        releasePlaybackResources()
        speechQueueOutcome.continuation.finish(throwing: CancellationError())
        speechQueueOutcome = AsyncThrowingStream<Never, Error>.makeStream()
    }

    // MARK: - Private

    private func perform(_ effects: OrderedSpeechQueue.Effects) {
        for speechRequest in effects.speechRequestsToStart {
            startSpeechRequest(speechRequest)
        }
        if let segmentToStartPlaying = effects.segmentToStartPlaying {
            startPlaying(segmentToStartPlaying)
        }
        finishSpeechQueueOutcomeIfQueueIsFinished()
    }

    private func finishSpeechQueueOutcomeIfQueueIsFinished() {
        if speechQueue.isFinished {
            speechQueueOutcome.continuation.finish()
        }
    }

    private func startSpeechRequest(_ speechRequest: OrderedSpeechQueue.SpeechRequest) {
        let segmentIndex = speechRequest.segmentIndex

        speechRequestTasksBySegmentIndex[segmentIndex] = Task {
            do {
                let audioData = try await fetchSpeechAudio(text: speechRequest.text)
                // A cancelled request belongs to a queue that was stopped; its
                // segment index may already be reused by the next answer.
                guard !Task.isCancelled else { return }
                speechRequestTasksBySegmentIndex[segmentIndex] = nil
                perform(speechQueue.speechAudioArrived(audioData, forSegmentIndex: segmentIndex))
            } catch {
                guard !Task.isCancelled else { return }
                failSpeech(forSegmentIndex: segmentIndex, underlyingError: error)
            }
        }
    }

    /// Sends `text` to the Worker's /tts route and returns the MP3 audio.
    private func fetchSpeechAudio(text: String) async throws -> Data {
        var request = URLRequest(url: proxyURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("audio/mpeg", forHTTPHeaderField: "Accept")

        let body: [String: Any] = [
            "text": text,
            "model_id": "eleven_flash_v2_5",
            "voice_settings": [
                "stability": 0.5,
                "similarity_boost": 0.75
            ]
        ]

        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw NSError(domain: "ElevenLabsTTS", code: -1,
                          userInfo: [NSLocalizedDescriptionKey: "Invalid response"])
        }

        guard (200...299).contains(httpResponse.statusCode) else {
            let errorBody = String(data: data, encoding: .utf8) ?? "Unknown error"
            throw NSError(domain: "ElevenLabsTTS", code: httpResponse.statusCode,
                          userInfo: [NSLocalizedDescriptionKey: "TTS API error (\(httpResponse.statusCode)): \(errorBody)"])
        }

        return data
    }

    private func startPlaying(_ segmentPlayback: OrderedSpeechQueue.SegmentPlayback) {
        let segmentIndex = segmentPlayback.segmentIndex

        do {
            let audioPlayer = try AVAudioPlayer(data: segmentPlayback.audioData)
            audioPlayer.delegate = self
            guard audioPlayer.play() else {
                throw NSError(domain: "ElevenLabsTTS", code: -2,
                              userInfo: [NSLocalizedDescriptionKey: "The audio player could not start playback"])
            }
            playingSegment = (segmentIndex: segmentIndex, audioPlayer: audioPlayer)
            print("🔊 ElevenLabs TTS: playing segment \(segmentIndex + 1), \(segmentPlayback.audioData.count / 1024)KB audio")
        } catch {
            failSpeech(forSegmentIndex: segmentIndex, underlyingError: error)
            return
        }

        playbackStartedHandlersBySegmentIndex.removeValue(forKey: segmentIndex)?()
    }

    private func playbackEnded(ofAudioPlayerWithIdentifier audioPlayerIdentifier: ObjectIdentifier, successfully: Bool) {
        // A player that was stopped or replaced must not advance the queue that is playing now.
        guard let endedSegment = playingSegment,
              ObjectIdentifier(endedSegment.audioPlayer) == audioPlayerIdentifier else {
            return
        }
        playingSegment = nil

        if successfully {
            perform(speechQueue.playbackFinished(forSegmentIndex: endedSegment.segmentIndex))
        } else {
            failSpeech(
                forSegmentIndex: endedSegment.segmentIndex,
                underlyingError: NSError(domain: "ElevenLabsTTS", code: -3,
                                         userInfo: [NSLocalizedDescriptionKey: "The audio could not be decoded"])
            )
        }
    }

    private func failSpeech(forSegmentIndex segmentIndex: Int, underlyingError: Error) {
        guard let failure = speechQueue.speechFailed(forSegmentIndex: segmentIndex) else { return }

        releasePlaybackResources()
        speechQueueOutcome.continuation.finish(throwing: SpeechQueueFailure(
            failedSegmentIndex: failure.failedSegmentIndex,
            numberOfEarlierSegmentsThatStartedPlaying: failure.numberOfEarlierSegmentsThatStartedPlaying,
            underlyingError: underlyingError
        ))
    }

    private func releasePlaybackResources() {
        playingSegment?.audioPlayer.stop()
        playingSegment = nil
        for speechRequestTask in speechRequestTasksBySegmentIndex.values {
            speechRequestTask.cancel()
        }
        speechRequestTasksBySegmentIndex.removeAll()
        playbackStartedHandlersBySegmentIndex.removeAll()
    }
}

extension ElevenLabsTTSClient: AVAudioPlayerDelegate {
    // AVAudioPlayer does not document which thread it calls its delegate on,
    // so the callback hops to the main actor. Only the player's identity
    // crosses over because AVAudioPlayer is not Sendable.
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let audioPlayerIdentifier = ObjectIdentifier(player)
        Task { @MainActor in
            self.playbackEnded(ofAudioPlayerWithIdentifier: audioPlayerIdentifier, successfully: flag)
        }
    }

    // AVAudioPlayer does not promise a did-finish callback after a decode
    // error, and without one the queue would wait on this segment forever.
    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        let audioPlayerIdentifier = ObjectIdentifier(player)
        Task { @MainActor in
            self.playbackEnded(ofAudioPlayerWithIdentifier: audioPlayerIdentifier, successfully: false)
        }
    }
}
