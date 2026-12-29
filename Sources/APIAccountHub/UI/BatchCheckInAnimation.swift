import SwiftUI

enum CheckInPhrase: String, CaseIterable {
    case eggs = "领鸡蛋啦～"
    case generation = "一代人有一代人的鸡蛋要领"
    case relay = "中转在手，天下我有"
    case genius = "等着吧，等我签完到，天才就降临了"
    case token = "Token 在手，我将亲赴中州"
    case battle = "中州没去成，我将亲临帝关之战"

    var symbol: String {
        switch self {
        case .eggs: "gift.fill"
        case .generation: "person.2.fill"
        case .relay: "paperplane.fill"
        case .genius: "sparkles"
        case .token: "ticket.fill"
        case .battle: "flag.fill"
        }
    }

    var lines: [ArraySlice<Character>] {
        let characters = Array(rawValue)
        guard characters.count > 12, let comma = characters.lastIndex(of: "，") else {
            return [characters[...]]
        }
        return [characters[...comma], characters[(comma + 1)...]]
    }

    static func random(excluding previous: Self? = nil) -> Self {
        allCases.filter { $0 != previous }.randomElement() ?? .eggs
    }
}

struct BatchCheckInAnimation: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phrase = CheckInPhrase.random()
    @State private var startedAt = Date.now

    var body: some View {
        let lines = phrase.lines
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: reduceMotion)) { context in
            let elapsed = reduceMotion ? 2.9 : context.date.timeIntervalSince(startedAt)
            let exit = smoothStep((elapsed - 3.22) / 0.28)
            VStack(spacing: 10) {
                emblem(elapsed: elapsed)
                VStack(spacing: 3) {
                    ForEach(lines.indices, id: \.self) { index in
                        animatedLine(lines[index], elapsed: elapsed)
                    }
                }
                .font(.system(size: lines.count == 1 ? 25 : 23, weight: .semibold, design: .rounded))
                .frame(height: 64)
            }
            .opacity(1 - exit)
            .offset(y: -4 * exit)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityHidden(true)
        .task {
            startedAt = .now
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(3500)) } catch { return }
                phrase = .random(excluding: phrase)
                startedAt = .now
            }
        }
    }

    private func emblem(elapsed: TimeInterval) -> some View {
        let entrance = smoothStep(elapsed / 0.38)
        let drift = reduceMotion ? 0 : sin(elapsed * .pi * 0.8)
        return ZStack {
            Image(systemName: phrase.symbol)
                .hubGlassIcon(size: 52)
                .rotationEffect(.degrees(-6 * (1 - entrance) + drift * 2))
                .offset(y: 4 * (1 - entrance) - drift * 2)
            Image(systemName: "sparkle")
                .font(.system(size: 12)).foregroundStyle(HubTheme.orange.opacity(0.8))
                .offset(x: 38, y: -13 - drift * 3)
            Image(systemName: "sparkle")
                .font(.system(size: 8)).foregroundStyle(HubTheme.orange.opacity(0.55))
                .offset(x: -38, y: 10 + drift * 2)
        }
        .opacity(entrance)
        .scaleEffect(0.92 + 0.08 * entrance)
    }

    private func animatedLine(_ line: ArraySlice<Character>, elapsed: TimeInterval) -> some View {
        // Slice indices carry the stagger across the line break without moving the baseline.
        let letters = HStack(spacing: 0.6) {
            ForEach(line.indices, id: \.self) { index in
                let reveal = smoothStep((elapsed - Double(index) * 0.032) / 0.38)
                Text(verbatim: String(line[index]))
                    .opacity(reveal)
                    .offset(y: 6 * (1 - reveal))
            }
        }
        return letters.overlay {
            if elapsed > 0.9 && elapsed < 2.7 {
                let position = (elapsed - 0.9) / 1.8 * 1.75
                LinearGradient(
                    colors: [.clear, HubTheme.orange, Color(red: 1, green: 0.72, blue: 0.17), HubTheme.orange, .clear],
                    startPoint: UnitPoint(x: position - 0.75, y: 0.34),
                    endPoint: UnitPoint(x: position, y: 0.66)
                )
                .mask(letters)
            }
        }
        .fixedSize()
    }

    private func smoothStep(_ value: Double) -> Double {
        let t = min(1, max(0, value))
        return t * t * (3 - 2 * t)
    }
}
