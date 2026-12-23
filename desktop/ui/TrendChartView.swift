import SwiftUI

struct TrendChartView: View {
    let points: [ChartPoint]
    let purposes: [PurposeItem]
    let unit: String
    let mode: ChartDisplayMode
    let loading: Bool
    let emptyMessage: String?
    @Binding var selectedDay: String?

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredIndex: Int? = nil

    private var validValues: [Double] {
        points.compactMap { point in
            guard let v = point.value, v.isFinite, v >= 0 else { return nil }
            return v
        }
    }

    private var maxY: Double {
        PurposeAnalysis.niceMax(validValues.max() ?? 0)
    }

    private var highlightedIndex: Int? {
        if let hoveredIndex { return hoveredIndex }
        if let selectedDay, let idx = points.firstIndex(where: { $0.date == selectedDay }) { return idx }
        return points.indices.last
    }

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let height = max(1, geo.size.height)
            let padLeft: CGFloat = width < 320 ? 32 : 42
            let padRight: CGFloat = 10
            let padTop: CGFloat = 12
            let padBottom: CGFloat = 26
            let plotWidth = max(1, width - padLeft - padRight)
            let plotHeight = max(1, height - padTop - padBottom)
            let count = max(1, points.count)
            let slot = plotWidth / CGFloat(count)
            let baseY = padTop + plotHeight
            let labelStep = max(2, Int(ceil(42.0 / max(1, Double(slot)))))

            ZStack(alignment: .topLeading) {
                // Grid lines & Y-axis labels
                gridLayer(width: width, padLeft: padLeft, padRight: padRight, plotHeight: plotHeight, baseY: baseY)

                // X-axis date labels
                xAxisLayer(width: width, height: height, padLeft: padLeft, slot: slot, labelStep: labelStep)

                // Bars (single-color or stacked by purpose)
                barsLayer(padLeft: padLeft, plotHeight: plotHeight, baseY: baseY, slot: slot)
                    .opacity(mode == .bar ? 1 : 0)
                    .allowsHitTesting(false)

                // Smooth bezier line + gradient area + dots
                lineLayer(padLeft: padLeft, plotHeight: plotHeight, baseY: baseY, slot: slot)
                    .opacity(mode == .line ? 1 : 0)
                    .allowsHitTesting(false)

                // Transparent interactive hit layer for hover & click
                Color.clear
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let location):
                            let relX = location.x - padLeft
                            let idx = max(0, min(points.count - 1, Int(floor(relX / max(1, slot)))))
                            if hoveredIndex != idx { hoveredIndex = idx }
                        case .ended:
                            hoveredIndex = nil
                        }
                    }
                    .onTapGesture {
                        guard let idx = hoveredIndex, points.indices.contains(idx) else { return }
                        let tapped = points[idx].date
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                            selectedDay = (selectedDay == tapped) ? nil : tapped
                        }
                    }

                // Hover tooltip
                if let idx = hoveredIndex, points.indices.contains(idx) {
                    let point = points[idx]
                    let cx = padLeft + slot * (CGFloat(idx) + 0.5)
                    let cy: CGFloat = {
                        guard let v = point.value, v.isFinite, v >= 0 else { return baseY - 12 }
                        return max(padTop + 6, baseY - CGFloat(v / maxY) * plotHeight)
                    }()
                    tooltipView(for: point)
                        .position(
                            x: min(max(cx, 78), max(78, width - 78)),
                            y: max(36, cy - (purposes.isEmpty ? 28 : 48))
                        )
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }

                // Empty state
                if let emptyMessage, validValues.isEmpty {
                    Text(emptyMessage)
                        .font(.system(size: 13))
                        .foregroundStyle(CampusTheme.muted(scheme))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .allowsHitTesting(false)
                }
            }
            .opacity(loading ? 0.32 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: loading)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.32), value: mode)
            .animation(reduceMotion ? nil : .spring(response: 0.52, dampingFraction: 0.86), value: points)
        }
    }

    @ViewBuilder
    private func gridLayer(width: CGFloat, padLeft: CGFloat, padRight: CGFloat, plotHeight: CGFloat, baseY: CGFloat) -> some View {
        ForEach(0...4, id: \.self) { step in
            let y = baseY - CGFloat(step) / 4.0 * plotHeight
            let tick = maxY * Double(step) / 4.0
            let formatted = tick == 0 ? "0" : (maxY < 10 ? String(format: "%.1f", tick) : String(format: "%.0f", tick))

            Path { path in
                path.move(to: CGPoint(x: padLeft, y: y))
                path.addLine(to: CGPoint(x: width - padRight, y: y))
            }
            .stroke(CampusTheme.line(scheme), lineWidth: 1)

            Text(formatted)
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(CampusTheme.muted(scheme))
                .frame(width: padLeft - 8, alignment: .trailing)
                .position(x: (padLeft - 8) / 2, y: y)
        }
    }

    @ViewBuilder
    private func xAxisLayer(width: CGFloat, height: CGFloat, padLeft: CGFloat, slot: CGFloat, labelStep: Int) -> some View {
        ForEach(Array(points.enumerated()), id: \.element.id) { index, point in
            let visible = (points.count - 1 - index) % labelStep == 0
            if visible {
                let cx = min(width - 18, padLeft + slot * (CGFloat(index) + 0.5))
                let shortDate = point.date.count >= 10 ? String(point.date.dropFirst(5)).replacingOccurrences(of: "-", with: "/") : point.date
                Text(shortDate)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(selectedDay == point.date ? CampusTheme.accent(scheme) : CampusTheme.muted(scheme))
                    .fontWeight(selectedDay == point.date ? .semibold : .regular)
                    .position(x: cx, y: height - 9)
            }
        }
    }

    @ViewBuilder
    private func barsLayer(padLeft: CGFloat, plotHeight: CGFloat, baseY: CGFloat, slot: CGFloat) -> some View {
        let barWidth = min(30, max(6, slot * 0.58))
        let hasPurposes = !purposes.isEmpty

        ForEach(Array(points.enumerated()), id: \.element.id) { index, point in
            let cx = padLeft + slot * (CGFloat(index) + 0.5)
            let isOn = highlightedIndex == index
            let isSelected = selectedDay == point.date

            if let total = point.value, total.isFinite, total >= 0 {
                if hasPurposes {
                    let stacks = stackedSegments(for: point, plotHeight: plotHeight)
                    ForEach(stacks) { seg in
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Color(hex: seg.colorHex))
                            .opacity(isOn || isSelected ? 1 : 0.82)
                            .overlay(
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .strokeBorder(CampusTheme.panel(scheme), lineWidth: 1.2)
                            )
                            .frame(width: barWidth, height: max(0, seg.height))
                            .position(x: cx, y: baseY - seg.bottomOffset - seg.height / 2)
                    }
                } else {
                    let barHeight = max(0, CGFloat(total / maxY) * plotHeight)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(CampusTheme.accent(scheme))
                        .opacity(isOn || isSelected ? 1 : 0.45)
                        .frame(width: barWidth, height: barHeight)
                        .position(x: cx, y: baseY - barHeight / 2)
                }
            }
        }
    }

    private struct BarSegment: Identifiable {
        let id: String
        let colorHex: UInt32
        let height: CGFloat
        let bottomOffset: CGFloat
    }

    private func stackedSegments(for point: ChartPoint, plotHeight: CGFloat) -> [BarSegment] {
        var result: [BarSegment] = []
        var offset: CGFloat = 0
        for item in purposes {
            let value = point.segments[item.key] ?? 0
            guard value > 0 else { continue }
            let h = CGFloat(value / maxY) * plotHeight
            result.append(BarSegment(id: item.key, colorHex: item.colorHex, height: h, bottomOffset: offset))
            offset += h
        }
        return result
    }

    @ViewBuilder
    private func lineLayer(padLeft: CGFloat, plotHeight: CGFloat, baseY: CGFloat, slot: CGFloat) -> some View {
        let chunks = continuousChunks(padLeft: padLeft, plotHeight: plotHeight, baseY: baseY, slot: slot)

        ZStack {
            ForEach(Array(chunks.enumerated()), id: \.offset) { _, chunk in
                if chunk.count > 1 {
                    smoothAreaPath(chunk, baseY: baseY)
                        .fill(
                            LinearGradient(
                                colors: [CampusTheme.accent(scheme).opacity(0.24), CampusTheme.accent(scheme).opacity(0)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    smoothLinePath(chunk)
                        .stroke(
                            CampusTheme.accent(scheme),
                            style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round)
                        )
                } else if let single = chunk.first {
                    Circle()
                        .fill(CampusTheme.accent(scheme))
                        .frame(width: 6, height: 6)
                        .position(single.point)
                }
            }

            ForEach(Array(points.enumerated()), id: \.element.id) { index, point in
                if let value = point.value, value.isFinite, value >= 0 {
                    let cx = padLeft + slot * (CGFloat(index) + 0.5)
                    let cy = baseY - CGFloat(value / maxY) * plotHeight
                    let isOn = highlightedIndex == index || selectedDay == point.date
                    Circle()
                        .fill(CampusTheme.panel(scheme))
                        .overlay(Circle().strokeBorder(CampusTheme.accent(scheme), lineWidth: 2))
                        .frame(width: 9, height: 9)
                        .position(x: cx, y: cy)
                        .opacity(isOn ? 1 : 0)
                }
            }
        }
    }

    private struct PlottedPoint {
        let index: Int
        let point: CGPoint
    }

    private func continuousChunks(padLeft: CGFloat, plotHeight: CGFloat, baseY: CGFloat, slot: CGFloat) -> [[PlottedPoint]] {
        var chunks: [[PlottedPoint]] = []
        var current: [PlottedPoint] = []
        for (index, item) in points.enumerated() {
            if let value = item.value, value.isFinite, value >= 0 {
                let cx = padLeft + slot * (CGFloat(index) + 0.5)
                let cy = baseY - CGFloat(value / maxY) * plotHeight
                current.append(PlottedPoint(index: index, point: CGPoint(x: cx, y: cy)))
            } else if !current.isEmpty {
                chunks.append(current)
                current = []
            }
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }

    private func smoothLinePath(_ chunk: [PlottedPoint]) -> Path {
        Path { path in
            guard let first = chunk.first else { return }
            path.move(to: first.point)
            for i in 1..<chunk.count {
                let a = chunk[i - 1].point
                let b = chunk[i].point
                let midX = (a.x + b.x) / 2
                path.addCurve(to: b, control1: CGPoint(x: midX, y: a.y), control2: CGPoint(x: midX, y: b.y))
            }
        }
    }

    private func smoothAreaPath(_ chunk: [PlottedPoint], baseY: CGFloat) -> Path {
        Path { path in
            guard let first = chunk.first, let last = chunk.last else { return }
            path.move(to: first.point)
            for i in 1..<chunk.count {
                let a = chunk[i - 1].point
                let b = chunk[i].point
                let midX = (a.x + b.x) / 2
                path.addCurve(to: b, control1: CGPoint(x: midX, y: a.y), control2: CGPoint(x: midX, y: b.y))
            }
            path.addLine(to: CGPoint(x: last.point.x, y: baseY))
            path.addLine(to: CGPoint(x: first.point.x, y: baseY))
            path.closeSubpath()
        }
    }

    @ViewBuilder
    private func tooltipView(for point: ChartPoint) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            let valueText = point.value.map { String(format: "%.2f %@", $0, unit) } ?? "暂无数据"
            Text("\(point.date)  \(valueText)")
                .font(.system(size: 12, weight: .semibold).monospacedDigit())

            if !purposes.isEmpty, point.value != nil {
                ForEach(purposes) { item in
                    let amount = point.segments[item.key] ?? 0
                    if amount > 0.001 {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(Color(hex: item.colorHex))
                                .frame(width: 7, height: 7)
                            Text("\(item.name) \(String(format: "%.2f 元", amount))")
                                .font(.system(size: 11.5).monospacedDigit())
                        }
                    }
                }
            }
        }
        .foregroundStyle(CampusTheme.panel(scheme))
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(CampusTheme.ink(scheme))
        )
        .shadow(color: Color.black.opacity(0.16), radius: 8, y: 3)
    }
}
