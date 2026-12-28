import SwiftUI

/// Jendela "Mengenai Rufus": pengembang, komponen sumber terbuka, dan rujukan teknis.
struct AboutView: View {
    private struct Component: Identifiable {
        var name: String
        var version: String
        var maker: String
        var link: URL
        var id: String { name }
    }

    private static let components = [
        Component(name: "Rufus", version: "4.16", maker: "Pete Batard",
                  link: URL(string: "https://github.com/pbatard/rufus")!),
        Component(name: "wimlib", version: "1.14.5", maker: "Eric Biggers",
                  link: URL(string: "https://wimlib.net/")!),
        Component(name: "NTFS-3G", version: "2026.12.17", maker: "Tuxera",
                  link: URL(string: "https://github.com/tuxera/ntfs-3g")!),
        Component(name: "e2fsprogs", version: "1.47.4", maker: "Theodore Ts'o",
                  link: URL(string: "https://e2fsprogs.sourceforge.net/")!),
        Component(name: "linux-refs", version: "2.0.0-beta6", maker: "nvaert1986",
                  link: URL(string: "https://github.com/nvaert1986/linux-refs")!),
        Component(name: "hivex", version: "1.3.26", maker: "Richard W.M. Jones",
                  link: URL(string: "https://libguestfs.org/hivex.3.html")!),
        Component(name: "GNU GRUB", version: "2.14", maker: "GNU Project",
                  link: URL(string: "https://www.gnu.org/software/grub/")!),
        Component(name: "FreeDOS & Syslinux", version: "1.4 / 6.04", maker: "FreeDOS, H. Peter Anvin",
                  link: URL(string: "https://www.freedos.org/")!),
    ]

    private var info: [String: Any] {
        Bundle.main.bundleIdentifier == "com.ridadev.rufus" ? (Bundle.main.infoDictionary ?? [:]) : [:]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 72, height: 72)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: "Rufus for Mac").font(.title.weight(.semibold))
                    Text(tr("Version ", "Versi ") + (info["CFBundleShortVersionString"] as? String ?? "1.4"))
                        .foregroundStyle(.secondary)
                    Text(tr("Creates bootable USB drives on macOS.", "Membuat flashdisk bootable di macOS."))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 4) {
                GridRow {
                    Text(tr("Developer", "Pengembang")).foregroundStyle(.secondary)
                    Text(verbatim: "Rizki Abdul Gofur")
                }
                GridRow {
                    Text(tr("Team", "Tim")).foregroundStyle(.secondary)
                    Link(destination: URL(string: "https://ridainovasi.com")!) { Text(verbatim: "RiDa Dev") }
                        .help(Text(verbatim: "https://ridainovasi.com"))
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(tr("Components & References", "Komponen & Rujukan Teknis")).font(.headline)
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 4) {
                    ForEach(Self.components) { item in
                        GridRow {
                            Link(destination: item.link) { Text(verbatim: item.name) }
                                .help(Text(verbatim: item.link.absoluteString))
                            Text(verbatim: item.version).monospacedDigit().foregroundStyle(.secondary)
                            Text(verbatim: item.maker)
                        }
                    }
                }
                Text(tr("Independent Swift app with bundled open-source boot and filesystem tools. See NOTICE.txt.",
                        "Aplikasi Swift independen dengan utilitas boot dan sistem file sumber terbuka bawaan. Lihat NOTICE.txt."))
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: info["NSHumanReadableCopyright"] as? String ?? "© 2026 Rizki Abdul Gofur")
                Text(tr("Unaffiliated with Pete Batard, the Rufus project, Microsoft, or Apple.",
                        "Tidak terafiliasi dengan Pete Batard, proyek Rufus, Microsoft, maupun Apple."))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.callout).foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(width: 480, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}
