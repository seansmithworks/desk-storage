import AppKit

// Renders the images in design/ from the app's own code.
//   Snapshots stages <out.png>
let args = CommandLine.arguments.dropFirst()
let usage = "usage: Snapshots stages <out.png>"

func run() throws {
    guard let command = args.first else { print(usage); exit(64) }
    switch command {
    case "stages" where args.count == 2:
        try IconSheet.render(to: URL(fileURLWithPath: args.last!))
    default:
        print(usage); exit(64)
    }
}

do { try run() } catch { FileHandle.standardError.write("Snapshots: \(error)\n".data(using: .utf8)!); exit(1) }
