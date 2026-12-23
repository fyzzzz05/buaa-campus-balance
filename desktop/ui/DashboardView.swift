import SwiftUI

struct DashboardView: View {
    @ObservedObject var store: AppStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var railNamespace
    @Namespace private var modeNamespace

    private var metric: MetricKind { store.selectedMetric }
    private var state: MetricState { store.currentMetricState }
    private var purposeSeries: PurposeSeries {
        PurposeAnalysis.build(metric: metric, state: state, scope: store.purposeScope)
    }

    private var validPoints: [Double] {
        purposeSeries.points.compactMap { point in
            guard let v = point.value, v.isFinite, v >= 0 else { return nil }
            return v
        }
    }

    private var filteredRecords: [CampusRecord] {
        let all = state.records
        guard let day = store.selectedDay else { return all }
        return all.filter { $0.date.hasPrefix(day) }
    }

    private var headerStamp: String {
        if let banner = store.statusBanner { return banner }
        guard let date = store.dashboard.savedAt ?? state.updatedAt else { return "" }
        let cal = Calendar.current
        let month = cal.component(.month, from: date)
        let day = cal.component(.day, from: date)
        let hour = String(format: "%02d", cal.component(.hour, from: date))
        let minute = String(format: "%02d", cal.component(.minute, from: date))
        return "更新于 \(month) 月 \(day) 日 \(hour):\(minute)"
    }

    private var panelSubtitle: String {
        let prefix = store.purposeScope.map { "\($0.title) · " } ?? ""
        if state.status == .ok, !state.history.isEmpty {
            let timeText: String
            if let updated = state.updatedAt {
                let f = DateFormatter()
                f.dateFormat = "HH:mm"
                timeText = " · 更新于 " + f.string(from: updated)
            } else {
                timeText = ""
            }
            return "\(prefix)近 14 天\(metric.usageLabel)（\(metric.unit)）\(timeText)"
        }
        return state.historyNote ?? (state.note.isEmpty ? "近 14 天" : state.note)
    }

    private var emptyChartMessage: String? {
        guard validPoints.isEmpty else { return nil }
        if state.status == .loading { return "正在查询" }
        if state.status != .ok { return state.note.isEmpty ? "暂时无法查询" : state.note }
        return state.historyNote ?? "暂无可展示的数据"
    }

    var body: some View {
        ZStack {
            CampusTheme.bg(scheme).ignoresSafeArea()

            VStack(spacing: 14) {
                topBar
                board
            }
            .padding(22)
            .frame(maxWidth: 1080, maxHeight: .infinity)
        }
        .sheet(isPresented: $store.showSettingsSheet) {
            SettingsSheet(store: store)
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Text("校园余额")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(CampusTheme.ink(scheme))

            Spacer()

            if !headerStamp.isEmpty {
                Text(headerStamp)
                    .font(.system(size: 12.5).monospacedDigit())
                    .foregroundStyle(CampusTheme.muted(scheme))
            }

            Button {
                store.openSettings()
            } label: {
                ZStack(alignment: .topTrailing) {
                    HStack(spacing: 5) {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("电表号")
                    }
                    if store.hasIncompleteMeters {
                        Circle()
                            .fill(CampusTheme.accent(scheme))
                            .frame(width: 7, height: 7)
                            .offset(x: 8, y: -4)
                    }
                }
            }
            .buttonStyle(PillButtonStyle())
            .noFocusOutline()

            Button("退出") {
                Task { await store.logout() }
            }
            .buttonStyle(PillButtonStyle())
            .noFocusOutline()
        }
        .padding(.horizontal, 4)
    }

    private var board: some View {
        GeometryReader { geo in
            let compact = geo.size.width < 720
            let railWidth: CGFloat = compact ? max(180, geo.size.width * 0.30) : min(304, max(256, geo.size.width * 0.28))

            HStack(spacing: 0) {
                sidebar(compact: compact)
                    .frame(width: railWidth)
                    .background(CampusTheme.side(scheme))
                    .overlay(alignment: .trailing) {
                        Rectangle().fill(CampusTheme.line(scheme)).frame(width: 1)
                    }

                mainPanel(compact: compact)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(CampusTheme.panel(scheme))
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(CampusTheme.line(scheme), lineWidth: 1)
            )
        }
    }

    private func sidebar(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(MetricKind.allCases) { kind in
                RailItemRow(
                    kind: kind,
                    state: store.dashboard[kind],
                    selected: store.selectedMetric == kind,
                    keyboardFocused: store.keyboardNavigationActive && store.selectedMetric == kind,
                    compact: compact,
                    namespace: railNamespace
                ) {
                    store.selectMetric(kind, viaKeyboard: false)
                }
            }

            Spacer(minLength: 4)

            if !compact {
                Text("↑ ↓ 切换 · R 刷新")
                    .font(.system(size: 11.5))
                    .foregroundStyle(CampusTheme.muted(scheme))
                    .padding(.horizontal, 10)
                    .padding(.bottom, 2)
            }
        }
        .padding(compact ? 10 : 14)
    }

    private func mainPanel(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header row
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(metric.title)
                        .font(.system(size: compact ? 18 : 20, weight: .semibold))
                        .foregroundStyle(CampusTheme.ink(scheme))
                        .id("title-\(metric.rawValue)")

                    Text(panelSubtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(CampusTheme.muted(scheme))
                        .lineLimit(2)

                    if state.status == .loginRequired {
                        Button("重新登录") {
                            store.returnToLoginForReauth()
                        }
                        .buttonStyle(PillButtonStyle())
                        .noFocusOutline()
                        .padding(.top, 6)
                    }
                }

                Spacer(minLength: 8)

                HStack(spacing: 10) {
                    refreshButton
                    modeSwitcher
                }
            }

            // Spending purpose chips / drill-down bar
            if !purposeSeries.items.isEmpty {
                purposeBar
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            // Chart
            TrendChartView(
                points: purposeSeries.points,
                purposes: purposeSeries.items,
                unit: metric.unit,
                mode: store.chartMode,
                loading: store.refreshing && state.status == .loading,
                emptyMessage: emptyChartMessage,
                selectedDay: $store.selectedDay
            )
            .frame(maxWidth: .infinity)
            .frame(minHeight: 170, maxHeight: store.showRecords ? 235 : .infinity)

            // Stats row + records toggle
            statsRow

            // Expandable transaction / usage details
            if store.showRecords {
                recordsDrawer
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .padding(compact ? 18 : 26)
        .animation(.spring(response: 0.36, dampingFraction: 0.86), value: store.showRecords)
        .animation(.spring(response: 0.36, dampingFraction: 0.86), value: store.purposeScope)
    }

    private var refreshButton: some View {
        RefreshSpinnerButton(refreshing: store.refreshing) {
            store.triggerRefresh()
        }
    }

    private var modeSwitcher: some View {
        HStack(spacing: 0) {
            ForEach(ChartDisplayMode.allCases) { item in
                let active = store.chartMode == item
                Button {
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.84)) {
                        store.chartMode = item
                    }
                } label: {
                    Text(item.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(active ? CampusTheme.onAccent(scheme) : CampusTheme.muted(scheme))
                        .frame(minWidth: 56)
                        .padding(.vertical, 6)
                        .padding(.horizontal, 10)
                        .background {
                            if active {
                                Capsule()
                                    .fill(CampusTheme.accent(scheme))
                                    .matchedGeometryEffect(id: "mode-thumb", in: modeNamespace)
                            }
                        }
                }
                .buttonStyle(.plain)
                .noFocusOutline()
            }
        }
        .padding(3)
        .background(Capsule().fill(CampusTheme.side(scheme)))
        .overlay(Capsule().strokeBorder(CampusTheme.line(scheme), lineWidth: 1))
    }

    private var purposeBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if store.purposeScope != nil {
                    Button {
                        store.clearDrillDown()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 11, weight: .semibold))
                            Text("全部用途")
                        }
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(CampusTheme.muted(scheme))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(CampusTheme.side(scheme)))
                        .overlay(Capsule().strokeBorder(CampusTheme.line(scheme), lineWidth: 1))
                    }
                    .buttonStyle(PressSpringButtonStyle(scale: 0.96))
                    .noFocusOutline()
                } else {
                    Text("用途")
                        .font(.system(size: 12))
                        .foregroundStyle(CampusTheme.muted(scheme))
                        .padding(.trailing, 2)
                }

                ForEach(purposeSeries.items) { item in
                    let chipLabel = HStack(spacing: 6) {
                        Circle()
                            .fill(Color(hex: item.colorHex))
                            .frame(width: 9, height: 9)
                        Text(item.name)
                            .font(.system(size: 12.5))
                            .foregroundStyle(CampusTheme.ink(scheme))
                        Text(String(format: "%.2f", item.total))
                            .font(.system(size: 12).monospacedDigit())
                            .foregroundStyle(CampusTheme.muted(scheme))
                        if item.canDrillDown {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(CampusTheme.muted(scheme))
                        }
                    }

                    if store.purposeScope == nil {
                        Button {
                            store.drillDown(item)
                        } label: {
                            chipLabel
                                .padding(.horizontal, 11)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(CampusTheme.side(scheme)))
                                .overlay(Capsule().strokeBorder(CampusTheme.line(scheme), lineWidth: 1))
                        }
                        .buttonStyle(PressSpringButtonStyle(scale: 0.96))
                        .noFocusOutline()
                    } else {
                        chipLabel
                            .padding(.horizontal, 6)
                            .padding(.vertical, 5)
                    }
                }
            }
        }
    }

    private var statsRow: some View {
        let sum = validPoints.reduce(0, +)
        let avg = validPoints.isEmpty ? nil : sum / Double(validPoints.count)
        let peak = validPoints.max()
        let sumLabel = validPoints.count == purposeSeries.points.count ? "14 天合计" : "已记录合计"

        return HStack(alignment: .bottom, spacing: 14) {
            statBlock(label: sumLabel, value: validPoints.isEmpty ? nil : sum)
            statBlock(label: "日均", value: avg)
            statBlock(label: "单日最高", value: peak)

            if !state.records.isEmpty {
                Spacer(minLength: 4)
                Button {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.85)) {
                        store.showRecords.toggle()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(store.selectedDay.map { "\($0.dropFirst(5)) 明细" } ?? "明细")
                        Image(systemName: store.showRecords ? "chevron.down" : "chevron.up")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                }
                .buttonStyle(PillButtonStyle())
                .noFocusOutline()
            }
        }
        .padding(.top, 14)
        .overlay(alignment: .top) {
            Rectangle().fill(CampusTheme.line(scheme)).frame(height: 1)
        }
    }

    private func statBlock(label: String, value: Double?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(CampusTheme.muted(scheme))
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value.map { String(format: "%.2f", $0) } ?? "—")
                    .font(.system(size: 21, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(CampusTheme.ink(scheme))
                    .smoothNumericText()
                if value != nil {
                    Text(metric.unit)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(CampusTheme.muted(scheme))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var recordsDrawer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let day = store.selectedDay {
                HStack(spacing: 8) {
                    Text("\(day) 记录（\(filteredRecords.count) 条）")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(CampusTheme.muted(scheme))
                    Button("显示全部") {
                        store.selectedDay = nil
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(CampusTheme.accent(scheme))
                    .buttonStyle(.plain)
                    .noFocusOutline()
                    Spacer()
                }
            }

            if filteredRecords.isEmpty {
                Text("当日暂无明细")
                    .font(.system(size: 12.5))
                    .foregroundStyle(CampusTheme.muted(scheme))
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 16)
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(filteredRecords.prefix(50).enumerated()), id: \.offset) { idx, record in
                            HStack(spacing: 12) {
                                Text(record.label)
                                    .font(.system(size: 13))
                                    .foregroundStyle(CampusTheme.ink(scheme))
                                    .lineLimit(1)
                                Spacer(minLength: 8)
                                Text(record.date)
                                    .font(.system(size: 11.5).monospacedDigit())
                                    .foregroundStyle(CampusTheme.muted(scheme))
                                Text(record.value)
                                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(CampusTheme.ink(scheme))
                                    .frame(minWidth: 64, alignment: .trailing)
                            }
                            .padding(.vertical, 7)
                            .padding(.horizontal, 10)
                            if idx < min(filteredRecords.count, 50) - 1 {
                                Divider().opacity(0.4)
                            }
                        }
                    }
                }
                .frame(maxHeight: 156)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(CampusTheme.side(scheme))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(CampusTheme.line(scheme), lineWidth: 1)
                )
            }
        }
    }
}

private struct RefreshSpinnerButton: View {
    let refreshing: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    @State private var spinning = false

    var body: some View {
        Button(action: action) {
            ZStack {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(hovered ? CampusTheme.accent(scheme) : CampusTheme.ink(scheme))
                    .opacity(refreshing ? 0 : 1)
                    .scaleEffect(refreshing ? 0.65 : 1)
                    .rotationEffect(.degrees(refreshing ? 90 : 0))

                if refreshing {
                    Circle()
                        .trim(from: 0.22, to: 1.0)
                        .stroke(
                            AngularGradient(
                                gradient: Gradient(colors: [
                                    CampusTheme.accent(scheme).opacity(0.0),
                                    CampusTheme.accent(scheme).opacity(0.32),
                                    CampusTheme.accent(scheme),
                                ]),
                                center: .center,
                                startAngle: .degrees(79.2),
                                endAngle: .degrees(360)
                            ),
                            style: StrokeStyle(lineWidth: 1.75, lineCap: .round)
                        )
                        .frame(width: 14, height: 14)
                        .rotationEffect(.degrees(spinning && !reduceMotion ? 360 : 0))
                        .animation(
                            reduceMotion ? nil : .linear(duration: 0.85).repeatForever(autoreverses: false),
                            value: spinning
                        )
                        .onAppear { spinning = true }
                        .onDisappear { spinning = false }
                        .transition(.scale(scale: 0.72).combined(with: .opacity))
                }
            }
            .frame(width: 34, height: 34)
            .background(
                Circle()
                    .fill(hovered ? CampusTheme.hover(scheme) : CampusTheme.side(scheme))
            )
            .overlay(
                Circle()
                    .strokeBorder(
                        hovered
                            ? CampusTheme.accent(scheme)
                            : (refreshing ? CampusTheme.accent(scheme).opacity(0.45) : CampusTheme.line(scheme)),
                        lineWidth: 1
                    )
            )
            .animation(.spring(response: 0.28, dampingFraction: 0.84), value: refreshing)
            .animation(.easeOut(duration: 0.16), value: hovered)
        }
        .buttonStyle(PressSpringButtonStyle(scale: 0.90))
        .noFocusOutline()
        .onHover { hovered = $0 }
        .help(refreshing ? "正在刷新，点击重新开始（R）" : "刷新数据（R）")
    }
}

private struct RailItemRow: View {
    let kind: MetricKind
    let state: MetricState
    let selected: Bool
    let keyboardFocused: Bool
    let compact: Bool
    let namespace: Namespace.ID
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var hovered = false

    private var warning: Bool {
        kind.isElectricity && state.isLowElectricityWarning
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: compact ? 3 : 5) {
                Text(kind.title)
                    .font(.system(size: compact ? 12 : 13, weight: .medium))
                    .foregroundStyle(selected ? CampusTheme.onAccent(scheme).opacity(0.88) : CampusTheme.muted(scheme))
                    .lineLimit(1)

                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(state.status == .ok && state.value != nil ? String(format: "%.2f", state.value!) : "—")
                        .font(.system(size: compact ? 24 : 32, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .foregroundStyle(
                            selected
                                ? CampusTheme.onAccent(scheme)
                                : (warning ? CampusTheme.warning(scheme) : CampusTheme.ink(scheme))
                        )
                        .smoothNumericText()

                    Text(kind.unit)
                        .font(.system(size: compact ? 12 : 13.5, weight: .medium))
                        .foregroundStyle(
                            selected
                                ? CampusTheme.onAccent(scheme).opacity(0.75)
                                : CampusTheme.muted(scheme)
                        )
                }

                if !compact {
                    Text(state.note.isEmpty ? " " : state.note)
                        .font(.system(size: 12))
                        .foregroundStyle(
                            selected
                                ? CampusTheme.onAccent(scheme).opacity(0.84)
                                : (warning ? CampusTheme.warning(scheme) : CampusTheme.muted(scheme))
                        )
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, compact ? 12 : 18)
            .padding(.vertical, compact ? 11 : 16)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(CampusTheme.accent(scheme))
                        .matchedGeometryEffect(id: "rail-pill", in: namespace)
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Color.white.opacity(keyboardFocused ? 0.12 : 0))
                        )
                } else if hovered {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(CampusTheme.hover(scheme))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .noFocusOutline()
        .onHover { hovered = $0 }
    }
}

struct RootView: View {
    @ObservedObject var store: AppStore

    var body: some View {
        Group {
            switch store.screen {
            case .login:
                LoginView(store: store)
                    .transition(.opacity)
            case .dashboard:
                DashboardView(store: store)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.24), value: store.screen)
        .frame(minWidth: 560, minHeight: 520)
    }
}
