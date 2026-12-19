import SwiftUI

struct SceneGridView: View {
    @Environment(\.colorScheme) private var scheme
    let scenes: [MijiaScene]
    let busySceneIds: Set<String>
    let onRun: (MijiaScene) -> Void
    var favoriteIds: Set<String> = []
    var onToggleFavorite: ((MijiaScene) -> Void)? = nil

    private let columns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    var body: some View {
        if scenes.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 26))
                    .foregroundStyle(GlassPalette.secondaryText(scheme))
                Text("暂无手动场景")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(GlassPalette.primaryText(scheme))
                Text("在米家 APP 的「智能 - 手动控制」中添加后即可一键执行")
                    .font(.system(size: 12))
                    .foregroundStyle(GlassPalette.secondaryText(scheme))
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, minHeight: 110)
            .padding(16)
        } else {
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(scenes) { scene in
                    SceneCardButton(
                        scene: scene,
                        isBusy: busySceneIds.contains(scene.id),
                        isFavorite: favoriteIds.contains(scene.id),
                        onTap: { onRun(scene) },
                        onToggleFavorite: onToggleFavorite.map { toggle in
                            { toggle(scene) }
                        }
                    )
                }
            }
        }
    }
}

private struct SceneCardButton: View {
    @Environment(\.colorScheme) private var scheme
    let scene: MijiaScene
    let isBusy: Bool
    var isFavorite: Bool = false
    let onTap: () -> Void
    var onToggleFavorite: (() -> Void)? = nil
    @State private var isHovered = false

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(GlassPalette.accent(scheme).opacity(scheme == .dark ? 0.22 : 0.12))
                        .frame(width: 32, height: 32)
                    if isBusy {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "play.fill")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(GlassPalette.accent(scheme))
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(scene.name)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(GlassPalette.primaryText(scheme))
                        .lineLimit(1)
                    Text(scene.homeName.isEmpty ? "手动场景" : scene.homeName)
                        .font(.system(size: 12))
                        .foregroundStyle(GlassPalette.secondaryText(scheme))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if let onToggleFavorite {
                    Button(action: onToggleFavorite) {
                        Image(systemName: isFavorite ? "star.fill" : "star")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(
                                isFavorite
                                    ? Color.yellow
                                    : GlassPalette.secondaryText(scheme)
                            )
                    }
                    .buttonStyle(.plain)
                    .help(isFavorite ? "取消收藏" : "收藏到首页")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
            .frostedGlassCard(cornerRadius: 16, hovered: isHovered)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isBusy)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovered = hovering
            }
        }
    }
}
