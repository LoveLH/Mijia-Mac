import SwiftUI

struct XiaoAICommandBar: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var store: MijiaStore
    @State private var commandText = ""
    @State private var showSpeakerPicker = false

    var body: some View {
        HStack(spacing: 8) {
            if store.speakers.count > 1 {
                Button {
                    showSpeakerPicker.toggle()
                } label: {
                    Image(systemName: "homepod.mini.fill")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(showSpeakerPicker ? Color.white : GlassPalette.accent(scheme))
                }
                .buttonStyle(GlassIconButtonStyle(size: 28, highlighted: showSpeakerPicker))
                .help("切换小爱音箱")
                .popover(isPresented: $showSpeakerPicker, arrowEdge: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(store.speakers) { speaker in
                            Button {
                                store.selectedSpeakerId = speaker.did
                                showSpeakerPicker = false
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: store.selectedSpeakerId == speaker.did ? "checkmark" : "homepod.mini.fill")
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .frame(width: 14)
                                    Text(speaker.displayName)
                                        .font(.system(size: 13, weight: .medium))
                                    Spacer()
                                }
                                .foregroundStyle(GlassPalette.primaryText(scheme))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(8)
                    .frame(minWidth: 160)
                }
            } else {
                Image(systemName: "waveform")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(GlassPalette.accent(scheme))
                    .frame(width: 24, height: 24)
            }

            TextField("给小爱发文字指令，例如：打开客厅灯", text: $commandText)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(GlassPalette.primaryText(scheme))
                .onSubmit { submit() }

            Button(action: submit) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(
                        commandText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? GlassPalette.secondaryText(scheme).opacity(0.45)
                            : GlassPalette.accent(scheme)
                    )
            }
            .buttonStyle(.plain)
            .disabled(commandText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frostedGlassCard(cornerRadius: 14)
    }

    private func submit() {
        let text = commandText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        commandText = ""
        store.sendSpeakerCommand(text)
    }
}
