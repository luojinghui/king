import AppKit

@main
struct MakeIcon {
    @MainActor static func main() throws {
        let out = CommandLine.arguments[1]
        let bitmap = KingIcon.ink.bitmap(size: 1024)
        try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
    }
}
