import CoreImage.CIFilterBuiltins
import SwiftUI

struct LoginQRView: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var store: MijiaStore

    private let context = CIContext()
    private let filter = CIFilter.qrCodeGenerator()

    var body: some View {
        VStack(spacing: 16) {
            Spacer(minLength: 8)

            VStack(spacing: 16) {
                Text("扫码登录米家账号")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(GlassPalette.primaryText(scheme))

                if let url = store.qrLoginURL, let qrImage = generateQRCode(from: url) {
                    Image(nsImage: qrImage)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 176, height: 176)
                        .padding(14)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .shadow(color: Color.black.opacity(0.08), radius: 10, y: 4)
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(GlassPalette.frostedCardFill(scheme))
                            .frame(width: 204, height: 204)
                        if store.qrErrorText == nil {
                            ProgressView()
                                .controlSize(.regular)
                        } else {
                            Image(systemName: "qrcode")
                                .font(.system(size: 40))
                                .foregroundStyle(GlassPalette.secondaryText(scheme))
                        }
                    }
                }

                Text(store.qrErrorText ?? store.qrStatusText)
                    .font(.system(size: 13))
                    .foregroundStyle(
                        store.qrErrorText != nil
                            ? GlassPalette.statusError
                            : GlassPalette.secondaryText(scheme)
                    )
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12)

                if store.qrErrorText != nil {
                    Button {
                        Task { await store.beginQRLogin() }
                    } label: {
                        Text("重新获取二维码")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 8)
                            .background(GlassPalette.accent(scheme))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity)
            .frostedGlassCard(cornerRadius: 18)

            Text("凭据仅保存在本机 ~/.config/mijia-api/auth.json")
                .font(.system(size: 12))
                .foregroundStyle(GlassPalette.secondaryText(scheme))

            Spacer(minLength: 8)
        }
        .padding(.horizontal, 16)
    }

    private func generateQRCode(from string: String) -> NSImage? {
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let outputImage = filter.outputImage else { return nil }
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }
}
