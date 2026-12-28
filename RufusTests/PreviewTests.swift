import XCTest
import SwiftUI

final class PreviewTests: TempCase {
    @MainActor func testWindow() throws {
        _ = NSApplication.shared
        let prefs = UserDefaults.standard
        let saved = prefs.string(forKey: "language")
        defer { prefs.set(saved, forKey: "language") }
        let path = try make("Win11_English_x64.iso", Data(count: 2048))
        let sample = try FileHandle(forWritingTo: path)
        try sample.truncate(atOffset: 6320000000)
        try sample.close()
        for language in ["id", "en"] {
            prefs.set(language, forKey: "language")
            let model = Model()
            model.options.image = try DiskImage(path)
            model.options.choose(.uefi)
            let window = NSWindow(contentRect:NSRect(x:0,y:0,width:510,height:600),
                                  styleMask:[.titled,.closable,.miniaturizable], backing:.buffered, defer:false)
            window.title = "Rufus 1.5"
            window.appearance = NSAppearance(named:.aqua)
            let folder = URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("build")
            func capture(_ name:String, _ view:NSView, width:CGFloat = 510, maxHeight:CGFloat = 700) throws {
                window.contentView = view
                window.setContentSize(view.fittingSize)
                window.layoutIfNeeded()
                let frame = try XCTUnwrap(view.superview)
                frame.layoutSubtreeIfNeeded()
                XCTAssertEqual(view.bounds.width,width,accuracy:1)
                XCTAssertGreaterThan(view.bounds.height,300)
                XCTAssertLessThan(view.bounds.height,maxHeight, "\(name)-\(language) height \(view.bounds.height)")
                let bitmap = try XCTUnwrap(frame.bitmapImageRepForCachingDisplay(in:frame.bounds))
                frame.cacheDisplay(in:frame.bounds,to:bitmap)
                let png = try XCTUnwrap(bitmap.representation(using:.png,properties:[:]))
                try png.write(to:folder.appendingPathComponent("\(name)-\(language).png"))
            }
            model.drives = [Drive(name:"USB Flash Drive",node:"disk8",id:0,size:32000000000,sector:512)]
            model.selected = 0
            model.options.label = "WIN11_X64"
            model.options.fs = "NTFS"
            try capture("rufus",NSHostingView(rootView:ContentView(model:model)))
            // Verify expanded advanced sections still fit without any scrollbar.
            model.options.scheme = "MBR"
            model.options.scan = true
            try capture("expanded",NSHostingView(rootView:ContentView(model:model,expandDrive:true,expandFormat:true)),maxHeight:720)
            model.options.scan = false
            model.drives = [Drive(name:"USB SSD",node:"disk8",id:0,size:128000000000,sector:512,fixed:true)]
            model.options.choose(.portable)
            model.options.scheme = "GPT"
            model.options.label = "WINDOWS"
            model.editions = [1:"Windows 11 Pro"]
            try capture("portable",NSHostingView(rootView:ContentView(model:model)))
            model.options.image = nil
            model.options.choose(.format)
            model.options.fs = "ReFS"
            model.options.cluster = 4096
            model.options.label = "DATA"
            try capture("refs",NSHostingView(rootView:ContentView(model:model)))
            var options = WindowsSetup()
            options.computer = "WORKSTATION"
            options.region = language == "id" ? "id-ID" : "en-US"
            options.zone = language == "id" ? "SE Asia Standard Time" : "Pacific Standard Time"
            options.keyboard = "en-US"
            options.noExpress = true
            let panel = NSHostingView(rootView:ExperienceView(options,portable:false) { _ in })
            try capture("windows",panel,width:680,maxHeight:560)
            try capture("about",NSHostingView(rootView:AboutView()),width:480,maxHeight:560)
        }
    }
}
