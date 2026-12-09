// Copyright (c) 2026 Sooho Jang
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// SPDX-License-Identifier: MPL-2.0

import Foundation

internal final class AtomicTempFile {
    let destination: URL
    let tempURL: URL
    private var handle: FileHandle?
    private var finished = false

    init(destination: URL, mode: mode_t = 0o644) throws {
        self.destination = destination
        let parent = destination.deletingLastPathComponent()
        let url = parent.appendingPathComponent(".\(destination.lastPathComponent).\(UUID().uuidString).tmp")
        do {
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        } catch {
            throw SheetError.fileIOFailed("Cannot create directory \(parent.path): \(error.localizedDescription)")
        }
        var targetMode = mode
        var existing = stat()
        let hasExisting = destination.withUnsafeFileSystemRepresentation { dst in
            dst.map { stat($0, &existing) == 0 } ?? false
        }
        if hasExisting {
            targetMode = existing.st_mode & 0o777
        }
        let fd = url.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            return open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, targetMode)
        }
        guard fd >= 0 else {
            throw SheetError.fileIOFailed("Cannot create temp file \(url.path): \(String(cString: strerror(errno)))")
        }
        if hasExisting {
            _ = fchmod(fd, targetMode)
        }
        tempURL = url
        handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    deinit {
        discard()
    }

    private func openHandle() throws -> FileHandle {
        guard let handle else { throw SheetError.fileIOFailed("Temp file already closed: \(tempURL.path)") }
        return handle
    }

    func write(_ data: Data) throws {
        try openHandle().write(contentsOf: data)
    }

    func seek(toOffset offset: UInt64) throws {
        try openHandle().seek(toOffset: offset)
    }

    func currentOffset() throws -> UInt64 {
        try openHandle().offset()
    }

    func commit() throws {
        let handle = try openHandle()
        try handle.synchronize()
        try handle.close()
        self.handle = nil
        let result = tempURL.withUnsafeFileSystemRepresentation { src in
            destination.withUnsafeFileSystemRepresentation { dst in
                guard let src, let dst else { return Int32(-1) }
                return rename(src, dst)
            }
        }
        guard result == 0 else {
            throw SheetError.fileIOFailed("Cannot move temp file to \(destination.path): \(String(cString: strerror(errno)))")
        }
        finished = true
    }

    func discard() {
        if let handle {
            try? handle.close()
            self.handle = nil
        }
        guard !finished else { return }
        finished = true
        try? FileManager.default.removeItem(at: tempURL)
    }
}

internal enum AtomicFile {
    static func write(_ data: Data, to url: URL, mode: mode_t = 0o644) throws {
        let file = try AtomicTempFile(destination: url, mode: mode)
        try file.write(data)
        try file.commit()
    }
}
