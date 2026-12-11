// Copyright (c) 2026 Sooho Jang
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// SPDX-License-Identifier: MPL-2.0

import Darwin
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
        let fd = try url.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { throw SheetError.fileIOFailed("Invalid temp file path") }
            let fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, targetMode)
            guard fd >= 0 else {
                let code = errno
                throw SheetError.fileIOFailed("Cannot create temp file \(url.path): \(String(cString: strerror(code)))")
            }
            if hasExisting {
                guard fchmod(fd, targetMode) == 0 else {
                    let code = errno
                    Darwin.close(fd)
                    unlink(path)
                    throw SheetError.fileIOFailed(
                        "Cannot set temp file permissions: \(String(cString: strerror(code)))")
                }
            }
            return fd
        }
        tempURL = url
        handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    deinit {
        discard()
    }

    private func withHandle<T>(_ operation: String, _ body: (FileHandle) throws -> T) throws -> T {
        guard let handle else {
            throw SheetError.fileIOFailed("Cannot \(operation) temp file \(tempURL.path): already closed")
        }
        do {
            return try body(handle)
        } catch let error as SheetError {
            throw error
        } catch {
            throw SheetError.fileIOFailed(
                "Cannot \(operation) temp file \(tempURL.path): \(error.localizedDescription)")
        }
    }

    func write(_ data: Data) throws {
        try withHandle("write to") { try $0.write(contentsOf: data) }
    }

    func seek(toOffset offset: UInt64) throws {
        try withHandle("seek in") { try $0.seek(toOffset: offset) }
    }

    func currentOffset() throws -> UInt64 {
        try withHandle("read offset of") { try $0.offset() }
    }

    func commit() throws {
        try withHandle("synchronize") { try $0.synchronize() }
        do {
            try withHandle("close") { try $0.close() }
        } catch {
            self.handle = nil
            throw error
        }
        self.handle = nil
        try tempURL.withUnsafeFileSystemRepresentation { src in
            guard let src else { throw SheetError.fileIOFailed("Invalid temp file path: \(tempURL.path)") }
            try destination.withUnsafeFileSystemRepresentation { dst in
                guard let dst else { throw SheetError.fileIOFailed("Invalid destination path: \(destination.path)") }
                if rename(src, dst) != 0 {
                    let code = errno
                    throw SheetError.fileIOFailed(
                        "Cannot move temp file to \(destination.path): \(String(cString: strerror(code)))")
                }
            }
        }
        finished = true
        // The rename is visible. Persist its directory entry where directory sync is supported.
        try syncParentDirectory()
    }

    private func syncParentDirectory() throws {
        try destination.deletingLastPathComponent().withUnsafeFileSystemRepresentation { path in
            guard let path else { throw SheetError.fileIOFailed("Invalid parent directory path") }
            let fd = open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
            guard fd >= 0 else {
                let code = errno
                if [EINVAL, ENOTSUP, EROFS, EACCES, EPERM].contains(code) { return }
                throw SheetError.fileIOFailed("Cannot open parent directory: \(String(cString: strerror(code)))")
            }
            let syncError = fsync(fd) == 0 ? 0 : errno
            _ = Darwin.close(fd)
            if syncError != 0 && ![EINVAL, ENOTSUP, EROFS].contains(syncError) {
                throw SheetError.fileIOFailed("Cannot sync parent directory: \(String(cString: strerror(syncError)))")
            }
        }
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
