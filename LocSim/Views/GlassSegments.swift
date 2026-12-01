import SwiftUI

/// A segmented choice whose selected segment is glass, like the buttons of a sheet. The system
/// control draws it solid white, which stands out on a half open sheet.
struct GlassSegments<Value: Hashable>: View {
    let title: LocalizedStringKey
    @Binding var selection: Value
    let options: [(value: Value, label: LocalizedStringKey)]
    @Namespace private var namespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options.indices, id: \.self) { index in
                let option = options[index]
                let selected = option.value == selection
                Button {
                    if reduceMotion {
                        selection = option.value
                    } else {
                        withAnimation(.snappy) { selection = option.value }
                    }
                } label: {
                    Text(option.label)
                        .font(.subheadline.weight(selected ? .semibold : .regular))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(.horizontal, 6)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background {
                            if selected {
                                SelectedSegment()
                                    .matchedGeometryEffect(id: "selected", in: namespace)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Capsule().fill(Color(.tertiarySystemFill)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(title))
    }
}

private struct SelectedSegment: View {
    var body: some View {
        #if compiler(>=6.2)
        if #available(iOS 26, *) {
            Color.clear.glassEffect(.regular, in: Capsule())
        } else {
            fallback
        }
        #else
        fallback
        #endif
    }

    private var fallback: some View {
        Capsule()
            .fill(.regularMaterial)
            .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
    }
}
