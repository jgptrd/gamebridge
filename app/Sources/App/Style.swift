// GameBridge — the app's look: colors, cards, rows and controls shared by its screens.
// Quiet surfaces and large numbers; green, orange and red mean "fine", "notice" and
// "act", always with a word beside them, and the lines of the chart use other colors.

import SwiftUI
import Charts

// MARK: - Colors

enum Theme {
    static let background = dynamic(light: (0.945, 0.945, 0.95), dark: (0.075, 0.075, 0.08))
    static let card = dynamic(light: (1, 1, 1), dark: (0.105, 0.105, 0.112))
    static let good = dynamic(light: (0.10, 0.44, 0.28), dark: (0.25, 0.73, 0.47))
    static let high = dynamic(light: (0.72, 0.36, 0.03), dark: (0.95, 0.60, 0.26))
    static let critical = dynamic(light: (0.75, 0.13, 0.13), dark: (0.98, 0.40, 0.37))
    static let cpuLine = dynamic(light: (0.14, 0.31, 0.82), dark: (0.42, 0.56, 1.0))
    static let gpuLine = dynamic(light: (0.45, 0.22, 0.76), dark: (0.70, 0.50, 0.95))
    static let border = Color.primary.opacity(0.09)
    static let well = Color.primary.opacity(0.07)
    static let track = Color.primary.opacity(0.13)

    private static func dynamic(light: (Double, Double, Double), dark: (Double, Double, Double)) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let c = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
        })
    }
}

enum Level {
    case good, high, critical
    init(_ v: Double?, high: Double, critical: Double) {
        guard let v else { self = .good; return }
        self = v >= critical ? .critical : v >= high ? .high : .good
    }
    static func temperature(_ v: Double?) -> Level { Level(v, high: 85, critical: 95) }

    var color: Color {
        switch self {
        case .good: return Theme.good
        case .high: return Theme.high
        case .critical: return Theme.critical
        }
    }
    /// Color is never the only sign.
    var word: String? {
        switch self {
        case .good: return nil
        case .high: return t("Alta", "High")
        case .critical: return t("Muy alta", "Very high")
        }
    }
}

// MARK: - Cards and rows

struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            .padding(.leading, 4).accessibilityAddTraits(.isHeader)
    }
}

struct Card<Content: View>: View {
    var title: String?
    var footer: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title { SectionTitle(title) }
            VStack(spacing: 0) { content }
                .frame(maxWidth: .infinity)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.5))
            if let footer {
                Text(footer).font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 4)
            }
        }
    }
}

struct Row<Trailing: View>: View {
    let title: String
    var badge: Badge?
    var detail: String?
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Text(title).font(.system(size: 13, weight: .medium))
                    badge
                }
                if let detail {
                    Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            trailing
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .frame(minHeight: 44)
    }
}

/// What is true right now, next to a row's title.
struct Badge: View {
    let text: String
    let symbol: String
    let color: Color
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 9, weight: .bold))
            Text(text).font(.system(size: 11, weight: .semibold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 7).frame(height: 18)
        .background(color.opacity(0.14), in: Capsule())
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

struct RowDivider: View {
    var body: some View { Rectangle().fill(Theme.border).frame(height: 1).padding(.horizontal, 14) }
}

// MARK: - Controls

/// Soft button for the rows; `role: .destructive` turns the text red.
struct WellButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Label(configuration: configuration) }

    private struct Label: View {
        let configuration: Configuration
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            configuration.label
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(configuration.role == .destructive ? Theme.critical : Color.primary)
                .padding(.horizontal, 11).frame(height: 26)
                .background(Color.primary.opacity(configuration.isPressed ? 0.2 : hovering ? 0.14 : 0.08),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle())
                .opacity(enabled ? 1 : 0.45)
                .onHover { hovering = $0 }
        }
    }
}

struct Choice<Value: Hashable>: Identifiable {
    let value: Value
    let label: String
    var symbol: String?
    /// Color of the option while it is the chosen one.
    var tint: Color?
    var id: Value { value }
}

/// Segmented control with a sliding selection.
struct Segmented<Value: Hashable>: View {
    let title: String
    let choices: [Choice<Value>]
    /// Takes the whole width, in equal parts.
    var wide = false
    @Binding var selection: Value
    @Namespace private var space
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            ForEach(choices) { c in
                let on = c.value == selection
                Button { selection = c.value } label: {
                    HStack(spacing: 5) {
                        if let s = c.symbol { Image(systemName: s).font(.system(size: 11, weight: .medium)) }
                        Text(c.label).font(.system(size: 12, weight: on ? .semibold : .medium))
                    }
                    .foregroundStyle(on ? AnyShapeStyle(c.tint ?? .primary) : AnyShapeStyle(.secondary))
                    .padding(.horizontal, wide ? 4 : 11).frame(maxWidth: wide ? .infinity : nil).frame(height: 24)
                    .background {
                        if on {
                            RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.selected)
                                .shadow(color: .black.opacity(0.12), radius: 1, y: 0.5)
                                .matchedGeometryEffect(id: "selected", in: space)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Theme.well, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .fixedSize(horizontal: !wide, vertical: true)
        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 1), value: selection)
        .accessibilityRepresentation {
            Picker(title, selection: $selection) { ForEach(choices) { Text($0.label).tag($0.value) } }
        }
    }
}

/// Pop-up menu with the look of the rows' buttons, for long or many options.
struct WellMenu: View {
    let title: String
    let label: String
    let options: [String]
    let selected: Int?
    let width: CGFloat
    let choose: (Int) -> Void

    var body: some View {
        Menu {
            ForEach(options.indices, id: \.self) { i in
                Toggle(options[i], isOn: Binding(get: { i == selected }, set: { _ in choose(i) }))
            }
        } label: {
            HStack(spacing: 6) {
                Text(label).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 10).frame(width: width, height: 26)
            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel(title).accessibilityValue(label)
    }
}

extension Theme {
    static let selected = dynamic(light: (1, 1, 1), dark: (0.235, 0.235, 0.25))
}

// MARK: - The Mac right now

/// One reading: label, big number, bar and a note.
struct Gauge: View {
    let title: String
    let value: String
    var unit = ""
    let fraction: Double?
    let level: Level
    let note: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(.system(size: 21, weight: .semibold)).monospacedDigit()
                Text(unit).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.track)
                    Capsule().fill(level.color).frame(width: g.size.width * min(1, max(0, fraction ?? 0)))
                }
            }
            .frame(height: 5)
            HStack(spacing: 5) {
                Text(note).foregroundStyle(.secondary).monospacedDigit()
                if let word = level.word { Text(word).fontWeight(.semibold).foregroundStyle(level.color) }
            }
            .font(.system(size: 11)).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Live readings, their history and, on Macs with a fan, its control.
struct MacStatus: View {
    @ObservedObject var monitor: Monitor
    var title: String? = t("Tu Mac ahora", "Your Mac now")
    var controlsFan = true
    @AppStorage("chartMinutes") private var minutes = 10

    var body: some View {
        Card(title: title) {
            HStack(alignment: .top, spacing: 20) {
                gauge("CPU", use: .cpuUse, temperature: .cpuTemp)
                gauge("GPU", use: .gpuUse, temperature: .gpuTemp)
                memory
                if monitor.hasFan { fan }
            }
            .padding(14)
            RowDivider()
            chart.padding(14)
            if monitor.hasFan, controlsFan {
                RowDivider()
                FanSection(monitor: monitor, fan: .shared)
            }
        }
        .onAppear { monitor.watch(true) }
        .onDisappear { monitor.watch(false) }
    }

    /// The bar is the load; its color is the temperature, since a busy GPU is normal in a game.
    private func gauge(_ title: String, use: Metric, temperature: Metric) -> some View {
        let v = monitor.values[use], heat = monitor.values[temperature]
        return Gauge(title: title, value: v.map { String(format: "%.0f", $0) } ?? "—", unit: "%",
                     fraction: v.map { $0 / 100 }, level: .temperature(heat), note: temperature.text(heat))
    }

    private var memory: some View {
        let total = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
        let used = monitor.memoryUsed
        let share = used.map { $0 / total * 100 }
        return Gauge(title: t("Memoria", "Memory"), value: share.map { String(format: "%.0f", $0) } ?? "—", unit: "%",
                     fraction: share.map { $0 / 100 }, level: Level(share, high: 85, critical: 95),
                     note: used.map { String(format: "%.1f / %.0f GB", $0, total) } ?? "—")
    }

    private var fan: some View {
        let v = monitor.values[.fan], range = monitor.fanRange
        let note = range.map { "\(Int($0.lowerBound)) – \(Int($0.upperBound))" } ?? " "
        return Gauge(title: t("Ventilador", "Fan"), value: v.map { String(format: "%.0f", $0) } ?? "—", unit: "RPM",
                     fraction: v.flatMap { v in range.map { v / $0.upperBound } }, level: .good, note: note)
    }

    private var chart: some View {
        let points = monitor.history.filter { $0.at.timeIntervalSinceNow > -Double(minutes) * 60 }
        return VStack(alignment: .leading, spacing: 10) {
            // In a narrow window the power gives way first, so nothing breaks in two lines.
            ViewThatFits(in: .horizontal) {
                chartHeader(power: t("Consumo ", "Power "))
                chartHeader(power: "")
                chartHeader(power: nil)
            }
            Chart {
                RuleMark(y: .value("", 95)).lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 4])).foregroundStyle(Theme.high.opacity(0.7))
                ForEach(points) { p in
                    LineMark(x: .value("t", p.at), y: .value("°C", p.cpu), series: .value("", "c\(p.run)"))
                        .foregroundStyle(Theme.cpuLine).lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    LineMark(x: .value("t", p.at), y: .value("°C", p.gpu), series: .value("", "g\(p.run)"))
                        .foregroundStyle(Theme.gpuLine)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: [5, 4]))
                }
            }
            .chartYScale(domain: 30...100)
            .chartXScale(domain: Date(timeIntervalSinceNow: -Double(minutes) * 60)...Date())
            .chartYAxis {
                AxisMarks(position: .trailing, values: [40, 60, 80, 95]) { v in
                    AxisGridLine().foregroundStyle(Theme.border)
                    AxisValueLabel { Text("\(v.as(Int.self) ?? 0)°").font(.system(size: 10)).monospacedDigit() }
                }
            }
            .chartXAxis(.hidden)
            .frame(height: 78)
            .overlay {
                if points.count < 2 {
                    Text(t("Reuniendo datos…", "Collecting data…")).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            .accessibilityLabel(t("Temperatura de CPU y GPU en el tiempo", "CPU and GPU temperature over time"))
        }
    }

    private func chartHeader(power: String?) -> some View {
        HStack(spacing: 14) {
            Text(t("Temperatura", "Temperature")).font(.system(size: 13, weight: .semibold)).fixedSize()
            legend("CPU", Theme.cpuLine, .cpuTemp).fixedSize()
            legend("GPU", Theme.gpuLine, .gpuTemp).fixedSize()
            Spacer(minLength: 0)
            if let power, let w = monitor.values[.power] {
                Text(power + String(format: "%.0f W", w))
                    .font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary).fixedSize()
            }
            Segmented(title: t("Periodo", "Period"),
                      choices: [Choice(value: 10, label: "10 min"), Choice(value: 60, label: "1 h")],
                      selection: $minutes)
        }
    }

    private func legend(_ name: String, _ color: Color, _ m: Metric) -> some View {
        HStack(spacing: 5) {
            Capsule().fill(color).frame(width: 12, height: 3)
            Text(name).foregroundStyle(.secondary)
            Text(m.text(monitor.values[m])).fontWeight(.semibold).monospacedDigit()
        }
        .font(.system(size: 11))
    }
}
