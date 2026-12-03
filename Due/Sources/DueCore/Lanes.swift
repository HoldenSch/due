import Foundation

/// Side-by-side layout for events that overlap in time, as a calendar draws them. Each cluster of overlapping ranges is split into columns
/// ("lanes"); a range gets one lane and the cluster's lane count, so its width is 1 / lanes of the day column.
public enum Lanes {
    public static func assign(_ ranges: [(start: Double, end: Double)]) -> [(lane: Int, lanes: Int, cluster: Int)] {
        var result = [(lane: Int, lanes: Int, cluster: Int)](repeating: (0, 1, 0), count: ranges.count)
        var clusterID = -1
        let order = ranges.indices.sorted { ranges[$0].start != ranges[$1].start ? ranges[$0].start < ranges[$1].start : ranges[$0].end < ranges[$1].end }
        var cluster: [Int] = [], laneEnds: [Double] = [], clusterEnd = -Double.infinity
        func close() {
            for i in cluster { result[i].lanes = max(laneEnds.count, 1); result[i].cluster = clusterID }
            cluster = []; laneEnds = []
        }
        for i in order {
            let r = ranges[i]
            if r.start >= clusterEnd { close(); clusterEnd = -Double.infinity; clusterID += 1 }
            let lane = laneEnds.firstIndex { $0 <= r.start } ?? laneEnds.count
            if lane == laneEnds.count { laneEnds.append(r.end) } else { laneEnds[lane] = r.end }
            result[i].lane = lane
            cluster.append(i); clusterEnd = max(clusterEnd, r.end)
        }
        close()
        return result
    }
}
