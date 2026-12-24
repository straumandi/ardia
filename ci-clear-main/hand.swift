import AppKit
import CoreGraphics
import Vision

let args = CommandLine.arguments
func number(_ index: Int) -> Double { Double(args[index])! }
func fail(_ text: String, _ code: Int32) -> Never { print(text); exit(code) }

func picture(_ file: String) -> CGImage {
  guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: file) as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { fail("no picture", 6) }
  return image
}
func drawn(_ image: CGImage, _ width: Int, _ height: Int, _ space: CGColorSpace, _ info: UInt32) -> CGContext {
  let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info)!
  context.interpolationQuality = .high
  context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
  return context
}
func words(_ file: String, _ screenWidth: Double) {
  let image = picture(file)
  let perPoint = Double(image.width) / screenWidth
  let times = perPoint < 2 ? 3 : 1
  let big = drawn(image, image.width * times, image.height * times, CGColorSpace(name: CGColorSpace.sRGB)!, CGImageAlphaInfo.premultipliedLast.rawValue).makeImage()!
  let request = VNRecognizeTextRequest()
  request.recognitionLevel = .accurate
  request.usesLanguageCorrection = false
  request.recognitionLanguages = ["en-US"]
  try! VNImageRequestHandler(cgImage: big).perform([request])
  let width = Double(image.width) / perPoint, height = Double(image.height) / perPoint
  func box(_ r: CGRect) -> [String: Any] { ["x": r.minX * width, "y": (1 - r.maxY) * height, "w": r.width * width, "h": r.height * height] }
  var lines: [[String: Any]] = []
  for one in request.results ?? [] {
    guard let best = one.topCandidates(1).first else { continue }
    var line = box(one.boundingBox)
    line["text"] = best.string
    var parts: [[String: Any]] = []
    var from = best.string.startIndex
    while from < best.string.endIndex {
      guard let begin = best.string[from...].firstIndex(where: { $0 != " " }) else { break }
      let end = best.string[begin...].firstIndex(of: " ") ?? best.string.endIndex
      var part = (try? best.boundingBox(for: begin..<end)).flatMap { $0 }.map { box($0.boundingBox) } ?? box(one.boundingBox)
      part["text"] = String(best.string[begin..<end])
      parts.append(part)
      from = end
    }
    line["words"] = parts
    lines.append(line)
  }
  print(String(data: try! JSONSerialization.data(withJSONObject: lines), encoding: .utf8)!)
}
func grey(_ area: String, _ file: String) -> [Double] {
  let shot = Process()
  shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
  shot.arguments = ["-x", "-R", area, file]
  try! shot.run()
  shot.waitUntilExit()
  let context = drawn(picture(file), 42, 30, CGColorSpaceCreateDeviceGray(), CGImageAlphaInfo.none.rawValue)
  let bytes = context.data!.bindMemory(to: UInt8.self, capacity: context.bytesPerRow * 30)
  return (0..<30).flatMap { y in (0..<42).map { x in Double(bytes[y * context.bytesPerRow + x]) } }
}

if args[1] == "allowed" { print("post events \(CGPreflightPostEventAccess()) accessibility \(AXIsProcessTrusted())"); exit(CGPreflightPostEventAccess() ? 0 : 3) }
if args[1] == "screen" { let size = CGDisplayBounds(CGMainDisplayID()); print("\(Int(size.width))x\(Int(size.height))"); exit(0) }
if args[1] == "words" { words(args[2], number(3)); exit(0) }

let pid = pid_t(args[2])!
let app = NSRunningApplication(processIdentifier: pid)
let source = CGEventSource(stateID: .hidSystemState)
func isFront() -> Bool {
  let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as! [[String: Any]]
  return (list.first { ($0[kCGWindowLayer as String] as? Int) == 0 }?[kCGWindowOwnerPID as String] as? Int32) == pid
}
func mouse(_ type: CGEventType, _ at: CGPoint, _ button: CGMouseButton, _ wait: UInt32) {
  CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: at, mouseButton: button)?.post(tap: .cghidEventTap)
  usleep(wait)
}
func click(_ at: CGPoint, _ right: Bool) {
  mouse(.mouseMoved, at, .left, 150_000)
  mouse(right ? .rightMouseDown : .leftMouseDown, at, right ? .right : .left, 60_000)
  mouse(right ? .rightMouseUp : .leftMouseUp, at, right ? .right : .left, 100_000)
}
func bringToFront() {
  for _ in 0..<20 { if isFront() && app?.isActive == true { return }; app?.activate(options: [.activateAllWindows]); usleep(150_000) }
  if !isFront() { fail("the window isn't in front", 5) }
}

switch args[1] {
case "front":
  bringToFront()
  print("in front")
case "key":
  bringToFront()
  let held = args.count > 4 ? args[4].split(separator: "+").map(String.init) : []
  let keys: [(String, CGKeyCode, CGEventFlags)] = [("command", 55, .maskCommand), ("shift", 56, .maskShift)]
  var flags: CGEventFlags = []
  func post(_ code: CGKeyCode, _ down: Bool, _ flags: CGEventFlags) {
    let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)!
    event.flags = flags
    event.post(tap: .cghidEventTap)
    usleep(35_000)
  }
  for (name, code, flag) in keys where held.contains(name) { flags.insert(flag); post(code, true, flags) }
  post(CGKeyCode(args[3])!, true, flags)
  post(CGKeyCode(args[3])!, false, flags)
  for (name, code, flag) in keys.reversed() where held.contains(name) { flags.remove(flag); post(code, false, flags) }
  print("pressed \(args[3]) \(held.joined(separator: "+"))")
case "click", "rightclick":
  if !isFront() { fail("the window isn't in front", 5) }
  click(CGPoint(x: number(3), y: number(4)), args[1] == "rightclick")
  print("clicked \(args[3]),\(args[4])")
case "clickandkill":
  if !isFront() { fail("the window isn't in front", 5) }
  let shown = grey(args[5], args[6])
  let usual = max(1, shown.reduce(0, +) / Double(shown.count))
  click(CGPoint(x: number(3), y: number(4)), false)
  let pressed = Date()
  while Date().timeIntervalSince(pressed) < 15 {
    let now = grey(args[5], args[6])
    let change = zip(now, shown).map { abs($0 - $1) }.reduce(0, +) / Double(now.count)
    if change > usual * 0.05 {
      let seen = Date()
      kill(pid, SIGKILL)
      print("the picture changed \(Int(seen.timeIntervalSince(pressed) * 1000)) ms after the click, killed \(Int(Date().timeIntervalSince(pressed) * 1000)) ms after it")
      exit(0)
    }
  }
  fail("NOT REACHED: the dialog didn't close", 7)
default: exit(2)
}
