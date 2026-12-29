//
//  ToggleRow.swift
//  App
//

import SwiftUI
import EngineKit

struct ToggleRow: View {
    let icon: String
    let title: String
    @Binding var isOn: Bool
    var offIcon: String?
    /// Optional input picker shown next to the switch when more than one device is available.
    var devices: [(id: String, name: String)] = []
    var selection: Binding<String?>?

    private var selectedName: String {
        devices.first { $0.id == selection?.wrappedValue }?.name ?? "Default"
    }

    var body: some View {
        HStack {
            Image(systemName: isOn ? icon : (offIcon ?? icon))
                .font(.system(size: 14))
                .foregroundStyle(isOn ? .primary : .tertiary)
                .frame(width: 22)

            Text(title)
                .font(.system(size: 13))
                .fixedSize()

            Spacer(minLength: Spacing.sm)

            if isOn, devices.count > 1, let selection {
                Menu {
                    Button("System Default") { selection.wrappedValue = nil }
                    Divider()
                    ForEach(devices, id: \.id) { device in
                        Button(device.name) { selection.wrappedValue = device.id }
                    }
                } label: {
                    Text(selectedName).lineLimit(1).truncationMode(.middle)
                }
                .menuStyle(.borderlessButton)
                .help(selectedName)
                .accessibilityLabel("\(title) input")
            }

            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }
}
