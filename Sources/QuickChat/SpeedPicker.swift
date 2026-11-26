import AppKit
import QuickChatCore
import SwiftUI

struct SpeedPicker: View {
    @ObservedObject var store: ChatStore

    var body: some View {
        if let selected = store.selectedSpeed {
            let speeds = store.speeds
            let apiKey = speeds.first?.id == .projectDefault
            Menu {
                Picker("Response speed", selection: Binding(
                    get: { store.selectedSpeed?.id ?? selected.id },
                    set: store.setSpeed
                )) {
                    Section("Response speed") {
                        ForEach(speeds.filter { !$0.id.accelerated }) { option in
                            row(option.id)
                        }
                    }
                    Section(apiKey ? "Higher API rates" : "More plan usage") {
                        ForEach(speeds.filter { $0.id.accelerated }) { option in
                            row(option.id)
                        }
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                selected.id.bolt
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 28, height: 28)
            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
            .help("Response speed · \(selected.id.title)")
            .accessibilityLabel("Response speed")
            .accessibilityValue(selected.id.title)
            .disabled(store.busy || store.loadingModels)
        }
    }

    private func row(_ kind: ResponseSpeed.Kind) -> some View {
        Label {
            Text(kind.title)
        } icon: {
            if kind == .projectDefault {
                Image(systemName: "slider.horizontal.3")
            } else {
                kind.bolt
            }
        }.tag(kind)
    }
}

private extension ResponseSpeed.Kind {
    var title: String {
        switch self {
        case .projectDefault: return "Project default"
        case .standard: return "Standard"
        case .fast: return "Fast"
        case .ultrafast: return "Ultrafast"
        }
    }

    var accelerated: Bool { self == .fast || self == .ultrafast }

    var bolt: Image {
        switch self {
        case .projectDefault, .standard: return Self.standardBolt
        case .fast: return Self.fastBolt
        case .ultrafast: return Self.ultrafastBolt
        }
    }

    private static let standardBolt = icon("standard")
    private static let fastBolt = icon("fast")
    private static let ultrafastBolt = icon("ultrafast")

    private static func icon(_ name: String) -> Image {
        let url = Bundle.main.url(forResource: name, withExtension: "svg", subdirectory: "SpeedIcons")
            ?? Bundle.module.url(forResource: name, withExtension: "svg", subdirectory: "SpeedIcons")
        guard let url, let icon = NSImage(contentsOf: url) else { return Image(systemName: "bolt") }
        icon.size = NSSize(width: 16, height: 16)
        icon.isTemplate = true
        return Image(nsImage: icon)
    }
}
