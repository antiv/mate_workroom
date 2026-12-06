import Carbon
import Cocoa
import FlutterMacOS
import PDFKit

private var mateHotKeyRef: EventHotKeyRef?
private weak var mateMainWindow: NSWindow?

private let mateHotKeyHandler: EventHandlerUPP = { _, _, _ in
  DispatchQueue.main.async {
    guard let win = mateMainWindow else { return }
    if NSApp.isActive && win.isVisible && !win.isMiniaturized {
      NSApp.hide(nil)
    } else {
      win.deminiaturize(nil)
      win.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
    }
  }
  return noErr
}

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    mateMainWindow = self
    registerGlobalHotKey()

    let docChannel = FlutterMethodChannel(
      name: "rs.antonijevic.mate.desktop/document_extractor",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    docChannel.setMethodCallHandler { call, result in
      if call.method == "readClipboardAttachments" {
        let pb = NSPasteboard.general
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
          result(["file_paths": urls.map { $0.path }])
          return
        }
        if let pngData = pb.data(forType: .png) {
          result(["image_png": FlutterStandardTypedData(bytes: pngData)])
          return
        }
        if let tiffData = pb.data(forType: .tiff),
           let rep = NSBitmapImageRep(data: tiffData),
           let pngData = rep.representation(using: .png, properties: [:]) {
          result(["image_png": FlutterStandardTypedData(bytes: pngData)])
          return
        }
        result(nil)
        return
      }

      guard let args = call.arguments as? [String: Any],
            let path = args["path"] as? String else {
        result(FlutterMethodNotImplemented)
        return
      }

      if call.method == "extractPdfText" {
        DispatchQueue.global(qos: .userInitiated).async {
          let url = URL(fileURLWithPath: path)
          guard let document = PDFDocument(url: url) else {
            DispatchQueue.main.async {
              result(FlutterError(
                code: "PDF_OPEN_FAILED",
                message: "Could not open PDF document.",
                details: nil
              ))
            }
            return
          }
          var pages: [String] = []
          pages.reserveCapacity(document.pageCount)
          for i in 0..<document.pageCount {
            if let pageText = document.page(at: i)?.string, !pageText.isEmpty {
              pages.append("--- Page \(i + 1) ---\n\(pageText)")
            }
          }
          let text = pages.joined(separator: "\n\n")
          DispatchQueue.main.async {
            result([
              "text": text,
              "page_count": document.pageCount,
            ])
          }
        }
        return
      }

      if call.method == "renderPdfPages" {
        let maxPages = (args["max_pages"] as? Int) ?? 10
        let width = (args["width"] as? Double) ?? 760.0
        DispatchQueue.global(qos: .userInitiated).async {
          let url = URL(fileURLWithPath: path)
          guard let document = PDFDocument(url: url) else {
            DispatchQueue.main.async {
              result(FlutterError(
                code: "PDF_OPEN_FAILED",
                message: "Could not open PDF document.",
                details: nil
              ))
            }
            return
          }
          let count = min(document.pageCount, maxPages)
          var rendered: [FlutterStandardTypedData] = []
          rendered.reserveCapacity(count)
          for i in 0..<count {
            guard let page = document.page(at: i) else { continue }
            let bounds = page.bounds(for: .mediaBox)
            let aspect = bounds.width > 0 ? bounds.height / bounds.width : 1.414
            let targetSize = NSSize(width: width, height: width * aspect)
            let img = page.thumbnail(of: targetSize, for: .mediaBox)
            if let tiff = img.tiffRepresentation,
               let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) {
              rendered.append(FlutterStandardTypedData(bytes: png))
            }
          }
          DispatchQueue.main.async {
            result([
              "pages": rendered,
              "total_pages": document.pageCount,
            ])
          }
        }
        return
      }

      result(FlutterMethodNotImplemented)
    }

    super.awakeFromNib()
  }

  /// Registers Option+Space (⌥Space) globally to summon or hide MATE Workroom.
  private func registerGlobalHotKey() {
    var eventType = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard),
      eventKind: UInt32(kEventHotKeyPressed)
    )
    InstallEventHandler(
      GetApplicationEventTarget(),
      mateHotKeyHandler,
      1,
      &eventType,
      nil,
      nil
    )

    let hotKeyID = EventHotKeyID(signature: OSType(0x4D415445), id: 1) // 'MATE'
    RegisterEventHotKey(
      UInt32(kVK_Space),
      UInt32(optionKey),
      hotKeyID,
      GetApplicationEventTarget(),
      0,
      &mateHotKeyRef
    )
  }
}
