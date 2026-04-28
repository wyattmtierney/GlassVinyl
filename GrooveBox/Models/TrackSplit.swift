import Foundation

struct TrackSplit: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var startTime: TimeInterval
    var endTime: TimeInterval
    var title: String
    var trackNumber: Int

    var duration: TimeInterval { endTime - startTime }

    static func placeholder(index: Int, startTime: TimeInterval, endTime: TimeInterval) -> TrackSplit {
        TrackSplit(
            startTime: startTime,
            endTime: endTime,
            title: "Track \(index)",
            trackNumber: index
        )
    }
}
