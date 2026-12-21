//
//  OrderedSpeechQueueTests.swift
//  leanring-buddyTests
//

import Foundation
import Testing
@testable import Clicky

private let firstAudio = Data([1])
private let secondAudio = Data([2])
private let thirdAudio = Data([3])

private func playback(_ segmentIndex: Int, _ audioData: Data) -> OrderedSpeechQueue.SegmentPlayback {
    OrderedSpeechQueue.SegmentPlayback(segmentIndex: segmentIndex, audioData: audioData)
}

struct OrderedSpeechQueueTests {

    @Test func audioArrivingOutOfOrderStillPlaysInEnqueueOrder() {
        var queue = OrderedSpeechQueue(maximumConcurrentSpeechRequests: 3)
        _ = queue.enqueueSegment(text: "one")
        _ = queue.enqueueSegment(text: "two")
        _ = queue.enqueueSegment(text: "three")

        let afterSecondAudio = queue.speechAudioArrived(secondAudio, forSegmentIndex: 1)
        let afterThirdAudio = queue.speechAudioArrived(thirdAudio, forSegmentIndex: 2)
        let afterFirstAudio = queue.speechAudioArrived(firstAudio, forSegmentIndex: 0)
        let afterFirstFinished = queue.playbackFinished(forSegmentIndex: 0)
        let afterSecondFinished = queue.playbackFinished(forSegmentIndex: 1)

        #expect(afterSecondAudio.segmentToStartPlaying == nil)
        #expect(afterThirdAudio.segmentToStartPlaying == nil)
        #expect(afterFirstAudio.segmentToStartPlaying == playback(0, firstAudio))
        #expect(afterFirstFinished.segmentToStartPlaying == playback(1, secondAudio))
        #expect(afterSecondFinished.segmentToStartPlaying == playback(2, thirdAudio))
    }

    @Test func audioArrivingWhileAnEarlierSegmentPlaysDoesNotInterruptIt() {
        var queue = OrderedSpeechQueue(maximumConcurrentSpeechRequests: 2)
        _ = queue.enqueueSegment(text: "one")
        _ = queue.enqueueSegment(text: "two")
        _ = queue.speechAudioArrived(firstAudio, forSegmentIndex: 0)

        let afterSecondAudio = queue.speechAudioArrived(secondAudio, forSegmentIndex: 1)

        #expect(afterSecondAudio.segmentToStartPlaying == nil)
    }

    @Test func nextSegmentWaitsForItsAudio() {
        var queue = OrderedSpeechQueue(maximumConcurrentSpeechRequests: 2)
        _ = queue.enqueueSegment(text: "one")
        _ = queue.enqueueSegment(text: "two")
        _ = queue.speechAudioArrived(firstAudio, forSegmentIndex: 0)

        let afterFirstFinished = queue.playbackFinished(forSegmentIndex: 0)
        let afterSecondAudio = queue.speechAudioArrived(secondAudio, forSegmentIndex: 1)

        #expect(afterFirstFinished.segmentToStartPlaying == nil)
        #expect(queue.hasUnfinishedSegments)
        #expect(afterSecondAudio.segmentToStartPlaying == playback(1, secondAudio))
    }

    @Test func segmentsStayUnfinishedUntilTheLastOneFinishesPlaying() {
        var queue = OrderedSpeechQueue(maximumConcurrentSpeechRequests: 2)
        #expect(!queue.hasUnfinishedSegments)

        _ = queue.enqueueSegment(text: "one")
        _ = queue.enqueueSegment(text: "two")
        #expect(queue.hasUnfinishedSegments)

        _ = queue.speechAudioArrived(firstAudio, forSegmentIndex: 0)
        _ = queue.speechAudioArrived(secondAudio, forSegmentIndex: 1)
        _ = queue.playbackFinished(forSegmentIndex: 0)
        #expect(queue.hasUnfinishedSegments)

        _ = queue.playbackFinished(forSegmentIndex: 1)
        #expect(!queue.hasUnfinishedSegments)
    }

    @Test func queueIsFinishedOnlyOnceEnqueueingEndedAndEverySegmentPlayed() {
        var queue = OrderedSpeechQueue(maximumConcurrentSpeechRequests: 2)
        _ = queue.enqueueSegment(text: "one")
        _ = queue.speechAudioArrived(firstAudio, forSegmentIndex: 0)
        _ = queue.playbackFinished(forSegmentIndex: 0)
        #expect(!queue.isFinished)

        _ = queue.enqueueSegment(text: "two")
        queue.finishEnqueueing()
        #expect(!queue.isFinished)

        _ = queue.speechAudioArrived(secondAudio, forSegmentIndex: 1)
        #expect(!queue.isFinished)

        _ = queue.playbackFinished(forSegmentIndex: 1)
        #expect(queue.isFinished)
    }

    @Test func queueWithNoSegmentsIsFinishedAsSoonAsEnqueueingEnds() {
        var queue = OrderedSpeechQueue(maximumConcurrentSpeechRequests: 2)
        #expect(!queue.isFinished)

        queue.finishEnqueueing()

        #expect(queue.isFinished)
    }

    @Test func noMoreThanTheAllowedNumberOfSpeechRequestsRunAtOnce() {
        var queue = OrderedSpeechQueue(maximumConcurrentSpeechRequests: 2)

        let firstEnqueue = queue.enqueueSegment(text: "one")
        let secondEnqueue = queue.enqueueSegment(text: "two")
        let thirdEnqueue = queue.enqueueSegment(text: "three")
        let fourthEnqueue = queue.enqueueSegment(text: "four")
        let afterSecondAudio = queue.speechAudioArrived(secondAudio, forSegmentIndex: 1)
        let afterFirstAudio = queue.speechAudioArrived(firstAudio, forSegmentIndex: 0)

        #expect(firstEnqueue?.segmentIndex == 0)
        #expect(firstEnqueue?.effects.speechRequestsToStart == [
            OrderedSpeechQueue.SpeechRequest(segmentIndex: 0, text: "one"),
        ])
        #expect(secondEnqueue?.effects.speechRequestsToStart == [
            OrderedSpeechQueue.SpeechRequest(segmentIndex: 1, text: "two"),
        ])
        #expect(thirdEnqueue?.effects.speechRequestsToStart == [])
        #expect(fourthEnqueue?.effects.speechRequestsToStart == [])
        #expect(afterSecondAudio.speechRequestsToStart == [
            OrderedSpeechQueue.SpeechRequest(segmentIndex: 2, text: "three"),
        ])
        #expect(afterFirstAudio.speechRequestsToStart == [
            OrderedSpeechQueue.SpeechRequest(segmentIndex: 3, text: "four"),
        ])
    }

    @Test func stopClearsEverythingAndIgnoresLateEvents() {
        var queue = OrderedSpeechQueue(maximumConcurrentSpeechRequests: 2)
        _ = queue.enqueueSegment(text: "one")
        _ = queue.enqueueSegment(text: "two")
        _ = queue.enqueueSegment(text: "three")
        _ = queue.speechAudioArrived(firstAudio, forSegmentIndex: 0)

        queue.stop()
        let afterLateAudio = queue.speechAudioArrived(secondAudio, forSegmentIndex: 1)
        let afterLateFinish = queue.playbackFinished(forSegmentIndex: 0)
        let lateFailure = queue.speechFailed(forSegmentIndex: 2)

        #expect(!queue.hasUnfinishedSegments)
        #expect(!queue.isFinished)
        #expect(afterLateAudio == OrderedSpeechQueue.Effects(speechRequestsToStart: [], segmentToStartPlaying: nil))
        #expect(afterLateFinish == OrderedSpeechQueue.Effects(speechRequestsToStart: [], segmentToStartPlaying: nil))
        #expect(lateFailure == nil)
    }

    @Test func queueStartsOverAfterStop() {
        var queue = OrderedSpeechQueue(maximumConcurrentSpeechRequests: 2)
        _ = queue.enqueueSegment(text: "old one")
        _ = queue.enqueueSegment(text: "old two")
        queue.finishEnqueueing()
        queue.stop()

        let enqueueAfterStop = queue.enqueueSegment(text: "new one")
        let afterAudio = queue.speechAudioArrived(firstAudio, forSegmentIndex: 0)

        #expect(enqueueAfterStop?.segmentIndex == 0)
        #expect(enqueueAfterStop?.effects.speechRequestsToStart == [
            OrderedSpeechQueue.SpeechRequest(segmentIndex: 0, text: "new one"),
        ])
        #expect(afterAudio.segmentToStartPlaying == playback(0, firstAudio))
    }

    @Test func failureAfterAnEarlierSegmentPlayedReportsThatItPlayed() {
        var queue = OrderedSpeechQueue(maximumConcurrentSpeechRequests: 2)
        _ = queue.enqueueSegment(text: "one")
        _ = queue.enqueueSegment(text: "two")
        _ = queue.speechAudioArrived(firstAudio, forSegmentIndex: 0)
        _ = queue.playbackFinished(forSegmentIndex: 0)

        let failure = queue.speechFailed(forSegmentIndex: 1)

        #expect(failure == OrderedSpeechQueue.Failure(failedSegmentIndex: 1, numberOfEarlierSegmentsThatStartedPlaying: 1))
    }

    @Test func failureBeforeAnySegmentPlayedReportsThatNothingStarted() {
        var queue = OrderedSpeechQueue(maximumConcurrentSpeechRequests: 2)
        _ = queue.enqueueSegment(text: "one")
        _ = queue.enqueueSegment(text: "two")

        let failure = queue.speechFailed(forSegmentIndex: 1)

        #expect(failure == OrderedSpeechQueue.Failure(failedSegmentIndex: 1, numberOfEarlierSegmentsThatStartedPlaying: 0))
    }

    @Test func segmentWhosePlaybackCouldNotStartIsNotCountedAsStarted() {
        var queue = OrderedSpeechQueue(maximumConcurrentSpeechRequests: 2)
        _ = queue.enqueueSegment(text: "one")
        _ = queue.enqueueSegment(text: "two")
        _ = queue.speechAudioArrived(firstAudio, forSegmentIndex: 0)
        _ = queue.playbackFinished(forSegmentIndex: 0)
        let afterSecondAudio = queue.speechAudioArrived(secondAudio, forSegmentIndex: 1)

        let failure = queue.speechFailed(forSegmentIndex: 1)

        #expect(afterSecondAudio.segmentToStartPlaying == playback(1, secondAudio))
        #expect(failure == OrderedSpeechQueue.Failure(failedSegmentIndex: 1, numberOfEarlierSegmentsThatStartedPlaying: 1))
    }

    @Test func firstSegmentWhosePlaybackCouldNotStartReportsNothingStarted() {
        var queue = OrderedSpeechQueue(maximumConcurrentSpeechRequests: 2)
        _ = queue.enqueueSegment(text: "one")
        _ = queue.speechAudioArrived(firstAudio, forSegmentIndex: 0)

        let failure = queue.speechFailed(forSegmentIndex: 0)

        #expect(failure == OrderedSpeechQueue.Failure(failedSegmentIndex: 0, numberOfEarlierSegmentsThatStartedPlaying: 0))
    }

    @Test func failureOfALaterSegmentCountsTheSegmentThatIsPlaying() {
        var queue = OrderedSpeechQueue(maximumConcurrentSpeechRequests: 3)
        _ = queue.enqueueSegment(text: "one")
        _ = queue.enqueueSegment(text: "two")
        _ = queue.enqueueSegment(text: "three")
        _ = queue.speechAudioArrived(firstAudio, forSegmentIndex: 0)

        let failure = queue.speechFailed(forSegmentIndex: 2)

        #expect(failure == OrderedSpeechQueue.Failure(failedSegmentIndex: 2, numberOfEarlierSegmentsThatStartedPlaying: 1))
    }

    @Test func nothingPlaysOrIsRequestedAfterAFailure() {
        var queue = OrderedSpeechQueue(maximumConcurrentSpeechRequests: 1)
        _ = queue.enqueueSegment(text: "one")
        _ = queue.enqueueSegment(text: "two")
        _ = queue.speechFailed(forSegmentIndex: 0)

        let enqueueAfterFailure = queue.enqueueSegment(text: "three")
        let afterLateAudio = queue.speechAudioArrived(secondAudio, forSegmentIndex: 1)
        let secondFailure = queue.speechFailed(forSegmentIndex: 1)
        queue.finishEnqueueing()

        #expect(enqueueAfterFailure == nil)
        #expect(afterLateAudio == OrderedSpeechQueue.Effects(speechRequestsToStart: [], segmentToStartPlaying: nil))
        #expect(secondFailure == nil)
        #expect(!queue.hasUnfinishedSegments)
        #expect(!queue.isFinished)
    }

    @Test func finishingASegmentThatIsNotPlayingChangesNothing() {
        var queue = OrderedSpeechQueue(maximumConcurrentSpeechRequests: 2)
        _ = queue.enqueueSegment(text: "one")
        _ = queue.enqueueSegment(text: "two")
        _ = queue.speechAudioArrived(secondAudio, forSegmentIndex: 1)

        let afterBogusFinish = queue.playbackFinished(forSegmentIndex: 1)
        let afterFirstAudio = queue.speechAudioArrived(firstAudio, forSegmentIndex: 0)

        #expect(afterBogusFinish.segmentToStartPlaying == nil)
        #expect(afterFirstAudio.segmentToStartPlaying == playback(0, firstAudio))
    }
}
