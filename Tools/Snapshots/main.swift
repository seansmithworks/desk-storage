import AppKit

// Renders the images in design/ from the app's own code.
//   Snapshots stages <out.png>                 icon contact sheet
//   Snapshots popover-demo <out.png>           popover from seeded demo data
//   Snapshots can-free [reclaimable.json] <dir>  Can free collapsed, all groups, one group's paths (demo groups by default)
//   Snapshots popover-real <folder> <out.png>  scans <folder> like the app does, renders it (never commit this one)
let args = Array(CommandLine.arguments.dropFirst())
let usage = "usage: Snapshots stages <out.png> | popover-demo <out.png> | can-free [reclaimable.json] <dir> | popover-real <folder> <out.png>"

/// Fixed clock for the demo so the image is stable: Tuesday 2026-12-08 14:30 local.
let demoNow = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 14, minute: 30))!

func run() throws {
    switch (args.first, args.count) {
    case ("stages", 2):
        try IconSheet.render(to: URL(fileURLWithPath: args[1]))
    case ("popover-demo", 2):
        try MainActor.assumeIsolated {
            try PopoverShots.render(DemoData.state(now: demoNow), to: URL(fileURLWithPath: args[1]))
        }
    case ("can-free", 2), ("can-free", 3):
        // Demo popover, Can free collapsed / all groups / one group's paths. Optional reclaimable.json replaces the demo groups.
        let state: PopoverState
        if args.count == 3 {
            guard let r = Reclaimable.load(from: URL(fileURLWithPath: (args[1] as NSString).expandingTildeInPath)) else {
                throw SnapshotError.render
            }
            state = DemoData.state(now: demoNow, reclaimable: r)
        } else {
            state = DemoData.state(now: demoNow)
        }
        let dir = URL(fileURLWithPath: args.last!)
        try MainActor.assumeIsolated {
            try PopoverShots.render(state, canFree: .collapsed, to: dir.appendingPathComponent("can-free-collapsed.png"))
            try PopoverShots.render(state, canFree: .showAll, to: dir.appendingPathComponent("can-free-show-all.png"))
            try PopoverShots.render(state, canFree: .paths, to: dir.appendingPathComponent("can-free-paths.png"))
        }
    case ("popover-real", 3):
        let folder = URL(fileURLWithPath: (args[1] as NSString).expandingTildeInPath)
        let start = Date()
        let scan = FolderScanner.measure(parents: [folder]).scan
        let seconds = Date().timeIntervalSince(start)
        let total = scan.projects.reduce(0) { $0 + $1.bytes }
        print(String(format: "scanned %d projects, %@, in %.1f s", scan.projects.count, Bytes.string(total), seconds))
        let state = PopoverState(now: Date(), volume: VolumeSample.read(),
                                 history: History(samples: VolumeSample.read().map { [$0] } ?? [], scans: [scan], drops: []),
                                 trackedFolders: [folder.path], scanProgress: nil)
        try MainActor.assumeIsolated { try PopoverShots.render(state, to: URL(fileURLWithPath: args[2])) }
    default:
        print(usage); exit(64)
    }
}

do { try run() } catch { FileHandle.standardError.write("Snapshots: \(error)\n".data(using: .utf8)!); exit(1) }
