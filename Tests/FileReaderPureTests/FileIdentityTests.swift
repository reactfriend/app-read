import Testing
import Foundation
@testable import FileReaderPure

/// 内容身份（`docs/技术选型与竞品对照.md` T2）。纯逻辑，Windows 上实测。
struct FileIdentityTests {

    private let head = String(repeating: "a", count: 64)
    private let tail = String(repeating: "b", count: 64)

    @Test func rejectsBadDigestsAndNegativeSize() {
        #expect(FileIdentity(size: -1, headDigest: head, tailDigest: tail, isWholeFile: false) == nil)
        #expect(FileIdentity(size: 10, headDigest: "abc", tailDigest: tail, isWholeFile: false) == nil)
        #expect(FileIdentity(size: 10, headDigest: head, tailDigest: String(repeating: "z", count: 64), isWholeFile: false) == nil)
    }

    @Test func normalizesDigestCase() throws {
        let upper = String(repeating: "A", count: 64)
        let identity = try #require(FileIdentity(size: 10, headDigest: upper, tailDigest: upper, isWholeFile: true))
        #expect(identity.headDigest == String(repeating: "a", count: 64))
    }

    @Test func smallFileIsSampledWhole() {
        let plan = FileIdentity.samplingPlan(size: 100)
        #expect(plan.count == 1)
        #expect(plan[0].role == .whole)
        #expect(plan[0].offset == 0)
        #expect(plan[0].length == 100)
    }

    @Test func emptyFileStillHasOnePlan() {
        let plan = FileIdentity.samplingPlan(size: 0)
        #expect(plan.count == 1)
        #expect(plan[0].role == .whole)
        #expect(plan[0].length == 0)
    }

    @Test func boundaryAtWholeFileLimit() {
        // 正好 2 MiB 仍整文件；多 1 字节转首尾采样
        let atLimit = FileIdentity.samplingPlan(size: Int64(FileIdentity.wholeFileLimit))
        #expect(atLimit.count == 1)
        #expect(atLimit[0].role == .whole)

        let over = FileIdentity.samplingPlan(size: Int64(FileIdentity.wholeFileLimit) + 1)
        #expect(over.count == 2)
        #expect(over[0].role == .head)
        #expect(over[0].offset == 0)
        #expect(over[1].role == .tail)
        #expect(over[1].offset == Int64(FileIdentity.wholeFileLimit) + 1 - Int64(FileIdentity.sampleWindowBytes))
        #expect(over[1].length == FileIdentity.sampleWindowBytes)
    }

    @Test func bookIDIsStableAndBounded() throws {
        let identity = try #require(FileIdentity(size: 1024, headDigest: head, tailDigest: tail, isWholeFile: true))
        #expect(identity.bookID.hasPrefix("1024-"))
        #expect(identity.bookID == "1024-\(String(repeating: "a", count: 16))-\(String(repeating: "b", count: 16))")
    }

    @Test func sameNameAndSizeButDifferentContentDoNotCollide() throws {
        // 这就是当初「放弃按指纹追踪」担心的场景：必须正反都成立
        let bookA = try #require(FileIdentity(size: 4096, headDigest: head, tailDigest: tail, isWholeFile: true))
        let bookB = try #require(FileIdentity(
            size: 4096,
            headDigest: String(repeating: "c", count: 64),
            tailDigest: tail,
            isWholeFile: true
        ))
        #expect(bookA.bookID != bookB.bookID)
        #expect(!bookA.matches(bookB))
    }

    @Test func sameContentDifferentPathMatches() throws {
        let a = try #require(FileIdentity(size: 4096, headDigest: head, tailDigest: tail, isWholeFile: true))
        let b = try #require(FileIdentity(size: 4096, headDigest: head, tailDigest: tail, isWholeFile: true))
        #expect(a.matches(b))
        #expect(a.bookID == b.bookID)
    }

    @Test func sizeDifferenceAloneBreaksMatch() throws {
        let a = try #require(FileIdentity(size: 4096, headDigest: head, tailDigest: tail, isWholeFile: true))
        let b = try #require(FileIdentity(size: 4097, headDigest: head, tailDigest: tail, isWholeFile: true))
        #expect(!a.matches(b))
    }

    @Test func codableRoundTrip() throws {
        let identity = try #require(FileIdentity(size: 2048, headDigest: head, tailDigest: tail, isWholeFile: true))
        let data = try JSONEncoder().encode(identity)
        let decoded = try JSONDecoder().decode(FileIdentity.self, from: data)
        #expect(decoded == identity)
    }
}
