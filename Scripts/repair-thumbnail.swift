#!/usr/bin/env swift
import AppKit
import CryptoKit
import Darwin

// macOS 27's legacy picker caches by path + name, without the bundle version.
// Repair only this saver's proven entry; retain a backup and leave every other
// cache, process, file flag, and system preference alone.
struct ThumbnailRepairError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    if !condition() { throw ThumbnailRepairError(message: message) }
}

func repair() throws {
    let arguments = Array(CommandLine.arguments.dropFirst())
    try require(arguments.count <= 1, "Usage: repair-thumbnail.swift [absolute-path-to-Starry Night.saver]")
    let home: URL
    if let directory = getpwuid(getuid())?.pointee.pw_dir {
        home = URL(fileURLWithPath: String(cString: directory), isDirectory: true)
    } else {
        home = FileManager.default.homeDirectoryForCurrentUser
    }
    let saver = arguments.first.map { URL(fileURLWithPath: $0).standardizedFileURL }
        ?? home.appendingPathComponent("Library/Screen Savers/Starry Night.saver")
    try require(saver.lastPathComponent == "Starry Night.saver", "Refusing to repair another screen saver's thumbnail.")
    guard let bundle = Bundle(url: saver),
          bundle.bundleIdentifier == "com.benoni.starrynight.saver",
          bundle.object(forInfoDictionaryKey: "CFBundleName") as? String == "Starry Night" else {
        throw ThumbnailRepairError(message: "The specified bundle is not the installed Starry Night saver.")
    }
    let moduleName = saver.deletingPathExtension().lastPathComponent
    let key = SHA256.hash(data: Data((saver.path + "-" + moduleName).utf8))
        .map { String(format: "%02x", $0) }.joined()
    let length = confstr(_CS_DARWIN_USER_CACHE_DIR, nil, 0)
    try require(length > 1, "macOS did not provide the user's cache directory.")
    var buffer = [CChar](repeating: 0, count: length)
    try require(confstr(_CS_DARWIN_USER_CACHE_DIR, &buffer, buffer.count) > 0,
                "Could not read the user's cache directory.")
    let cache = URL(fileURLWithPath: String(cString: buffer), isDirectory: true)
        .appendingPathComponent("com.apple.wallpaper.extension.legacy/com.apple.wallpaper.legacy.thumbnails", isDirectory: true)
        .appendingPathComponent(key + ".png")
    let manager = FileManager.default
    guard manager.fileExists(atPath: cache.path) else {
        print("No cached Starry Night thumbnail needs repair.")
        return
    }
    let attributes = try manager.attributesOfItem(atPath: cache.path)
    try require(attributes[.type] as? FileAttributeType == .typeRegular,
                "Refusing to replace a cache entry that is not a regular file.")
    let original = try Data(contentsOf: cache)
    guard let previous = NSBitmapImageRep(data: original),
          (1...4096).contains(previous.pixelsWide), (1...4096).contains(previous.pixelsHigh),
          let source = bundle.image(forResource: "thumbnail"),
          source.size.width > 0, source.size.height > 0,
          let rendered = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: previous.pixelsWide,
            pixelsHigh: previous.pixelsHigh, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0),
          let context = NSGraphicsContext(bitmapImageRep: rendered) else {
        throw ThumbnailRepairError(message: "Could not decode or render the Starry Night thumbnail.")
    }
    let size = NSSize(width: previous.pixelsWide, height: previous.pixelsHigh)
    rendered.size = size
    let scale = max(size.width / source.size.width, size.height / source.size.height)
    let fitted = NSSize(width: source.size.width * scale, height: source.size.height * scale)
    let rectangle = NSRect(x: (size.width - fitted.width) / 2, y: (size.height - fitted.height) / 2,
                           width: fitted.width, height: fitted.height)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    source.draw(in: rectangle, from: .zero, operation: .copy, fraction: 1)
    context.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()
    guard let replacement = rendered.representation(using: .png, properties: [:]) else {
        throw ThumbnailRepairError(message: "Could not encode the replacement thumbnail.")
    }
    guard replacement != original else {
        print("Starry Night's cached thumbnail is already current.")
        return
    }
    let backups = home.appendingPathComponent("Library/Application Support/Starry Night/Backups/Thumbnails", isDirectory: true)
    try manager.createDirectory(at: backups, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
    let backup = backups.appendingPathComponent("\(stamp)-\(UUID().uuidString)-\(key).png")
    try manager.copyItem(at: cache, to: backup)
    // Refuse to clobber a simultaneous refresh by macOS after making the backup.
    let current = try Data(contentsOf: cache)
    try require(current == original,
                "macOS refreshed this thumbnail during repair. Its new image was left intact.")
    try replacement.write(to: cache, options: .atomic)
    print("Repaired only Starry Night's \(previous.pixelsWide)×\(previous.pixelsHigh) picker thumbnail.")
    print("Backup: \(backup.path)")
    print("Reopen the Screen Saver picker to see the updated image.")
}

do { try repair() }
catch { fputs("Thumbnail repair: \(error.localizedDescription)\n", stderr); exit(1) }
