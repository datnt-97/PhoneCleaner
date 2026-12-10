import SwiftUI

struct Card<Content: View>: View {
    var padding: CGFloat
    let content: Content

    init(padding: CGFloat = 16, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

struct RingGauge: View {
    let progress: Double
    var lineWidth: CGFloat = 14
    var colors: [Color] = [.blue, .purple]

    var body: some View {
        ZStack {
            Circle().stroke(Color.gray.opacity(0.2), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(max(progress, 0.005), 1))
                .stroke(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.6), value: progress)
        }
    }
}

struct BarSegment: Identifiable {
    let id = UUID()
    let label: String
    let value: Double
    let color: Color
}

struct StackedBar: View {
    let segments: [BarSegment]
    let total: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(segments) { s in
                        RoundedRectangle(cornerRadius: 4)
                            .fill(s.color)
                            .frame(width: max(0, geo.size.width * s.value / max(total, 1)))
                    }
                    Spacer(minLength: 0)
                }
                .background(Color.gray.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
            }
            .frame(height: 14)

            HStack(spacing: 12) {
                ForEach(segments) { s in
                    HStack(spacing: 4) {
                        Circle().fill(s.color).frame(width: 8, height: 8)
                        Text(s.label).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

struct ActionCard: View {
    let title: String
    let value: String
    let subtitle: String
    let icon: String
    let color: Color

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(color.gradient, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Text(value).font(.title3.bold()).lineLimit(1).minimumScaleFactor(0.7)
                Text(title).font(.subheadline.weight(.semibold))
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
