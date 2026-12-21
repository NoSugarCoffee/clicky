//
//  OrderedSpeechQueue.swift
//  leanring-buddy
//
//  Decides what happens next when an answer is spoken one segment at a time:
//  which speech requests to send and which segment's audio to play. Audio is
//  requested for several segments at once but played strictly in the order
//  the segments were enqueued.
//
//  A value type with no audio or network dependency, so the ordering rules
//  are unit tested. ElevenLabsTTSClient feeds it events and carries out the
//  effects it returns.
//

import Foundation

nonisolated struct OrderedSpeechQueue {
    struct SpeechRequest: Equatable {
        let segmentIndex: Int
        let text: String
    }

    struct SegmentPlayback: Equatable {
        let segmentIndex: Int
        let audioData: Data
    }

    /// What the caller must do after an event.
    struct Effects: Equatable {
        var speechRequestsToStart: [SpeechRequest]
        var segmentToStartPlaying: SegmentPlayback?
    }

    struct Failure: Equatable {
        let failedSegmentIndex: Int
        /// How many segments before the failed one had started playing, which
        /// is how much of the answer was heard.
        let numberOfEarlierSegmentsThatStartedPlaying: Int
    }

    private enum SegmentState {
        case waitingToRequestSpeech(text: String)
        case requestingSpeech
        case audioReady(Data)
        case playing
    }

    private enum Phase {
        case acceptingSegments
        /// No more segments will be enqueued; the queue is finished once the
        /// ones it holds have played.
        case enqueueingFinished
        /// A segment's speech failed. Everything is dropped and further events
        /// are ignored until `stop()`, so nothing plays after the failure.
        case failed
    }

    private let maximumConcurrentSpeechRequests: Int
    private var phase: Phase = .acceptingSegments
    /// Segments that have not finished playing. Finished ones are removed.
    private var unfinishedSegmentStatesByIndex: [Int: SegmentState] = [:]
    private var nextSegmentIndexToEnqueue = 0
    private var nextSegmentIndexToPlay = 0

    init(maximumConcurrentSpeechRequests: Int) {
        self.maximumConcurrentSpeechRequests = maximumConcurrentSpeechRequests
    }

    var hasUnfinishedSegments: Bool {
        !unfinishedSegmentStatesByIndex.isEmpty
    }

    /// True once enqueueing has ended and every segment has played to its end.
    var isFinished: Bool {
        phase == .enqueueingFinished && unfinishedSegmentStatesByIndex.isEmpty
    }

    /// Returns nil when the queue no longer accepts segments.
    mutating func enqueueSegment(text: String) -> (segmentIndex: Int, effects: Effects)? {
        guard phase == .acceptingSegments else { return nil }

        let segmentIndex = nextSegmentIndexToEnqueue
        nextSegmentIndexToEnqueue += 1
        unfinishedSegmentStatesByIndex[segmentIndex] = .waitingToRequestSpeech(text: text)

        return (segmentIndex: segmentIndex, effects: takeNextEffects())
    }

    mutating func speechAudioArrived(_ audioData: Data, forSegmentIndex segmentIndex: Int) -> Effects {
        guard case .requestingSpeech = unfinishedSegmentStatesByIndex[segmentIndex] else {
            return Effects(speechRequestsToStart: [], segmentToStartPlaying: nil)
        }

        unfinishedSegmentStatesByIndex[segmentIndex] = .audioReady(audioData)
        return takeNextEffects()
    }

    mutating func playbackFinished(forSegmentIndex segmentIndex: Int) -> Effects {
        guard case .playing = unfinishedSegmentStatesByIndex[segmentIndex] else {
            return Effects(speechRequestsToStart: [], segmentToStartPlaying: nil)
        }

        unfinishedSegmentStatesByIndex[segmentIndex] = nil
        nextSegmentIndexToPlay = segmentIndex + 1
        return takeNextEffects()
    }

    /// Returns nil when the segment is not one the queue is still working on.
    mutating func speechFailed(forSegmentIndex segmentIndex: Int) -> Failure? {
        guard unfinishedSegmentStatesByIndex[segmentIndex] != nil else { return nil }

        // Segments play in order, so the ones that started are those before
        // the next one to play, plus that one when it is playing. The failed
        // segment itself is left out: it may have been handed out to play and
        // then failed to start.
        var startedSegmentCount = nextSegmentIndexToPlay
        if case .playing = unfinishedSegmentStatesByIndex[nextSegmentIndexToPlay] {
            startedSegmentCount += 1
        }
        let failure = Failure(
            failedSegmentIndex: segmentIndex,
            numberOfEarlierSegmentsThatStartedPlaying: min(segmentIndex, startedSegmentCount)
        )
        unfinishedSegmentStatesByIndex.removeAll()
        phase = .failed
        return failure
    }

    mutating func finishEnqueueing() {
        guard phase == .acceptingSegments else { return }
        phase = .enqueueingFinished
    }

    mutating func stop() {
        self = OrderedSpeechQueue(maximumConcurrentSpeechRequests: maximumConcurrentSpeechRequests)
    }

    private mutating func takeNextEffects() -> Effects {
        Effects(
            speechRequestsToStart: takeSpeechRequestsToStart(),
            segmentToStartPlaying: takeSegmentToStartPlaying()
        )
    }

    private mutating func takeSpeechRequestsToStart() -> [SpeechRequest] {
        var runningSpeechRequestCount = unfinishedSegmentStatesByIndex.values.count { segmentState in
            if case .requestingSpeech = segmentState { return true }
            return false
        }
        var speechRequestsToStart: [SpeechRequest] = []

        for segmentIndex in unfinishedSegmentStatesByIndex.keys.sorted() {
            guard runningSpeechRequestCount < maximumConcurrentSpeechRequests else { break }
            guard case .waitingToRequestSpeech(let text) = unfinishedSegmentStatesByIndex[segmentIndex] else {
                continue
            }

            unfinishedSegmentStatesByIndex[segmentIndex] = .requestingSpeech
            runningSpeechRequestCount += 1
            speechRequestsToStart.append(SpeechRequest(segmentIndex: segmentIndex, text: text))
        }

        return speechRequestsToStart
    }

    private mutating func takeSegmentToStartPlaying() -> SegmentPlayback? {
        guard case .audioReady(let audioData) = unfinishedSegmentStatesByIndex[nextSegmentIndexToPlay] else {
            return nil
        }

        unfinishedSegmentStatesByIndex[nextSegmentIndexToPlay] = .playing
        return SegmentPlayback(segmentIndex: nextSegmentIndexToPlay, audioData: audioData)
    }
}
