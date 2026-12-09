// Copyright (c) 2026 Sooho Jang
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// SPDX-License-Identifier: MPL-2.0

import Foundation
import libxml2

internal final class XMLStreamReader {
    struct Scope {
        let depth: Int32
        let empty: Bool
    }

    private static let options = Int32(
        XML_PARSE_NONET.rawValue | XML_PARSE_NOERROR.rawValue | XML_PARSE_NOWARNING.rawValue)
    private static let textType = Int32(XML_READER_TYPE_TEXT.rawValue)
    private static let cdataType = Int32(XML_READER_TYPE_CDATA.rawValue)
    private static let whitespaceType = Int32(XML_READER_TYPE_WHITESPACE.rawValue)
    private static let significantWhitespaceType = Int32(XML_READER_TYPE_SIGNIFICANT_WHITESPACE.rawValue)
    private static let elementType = Int32(XML_READER_TYPE_ELEMENT.rawValue)
    private static let doctypeType = Int32(XML_READER_TYPE_DOCUMENT_TYPE.rawValue)
    private static let entityRefType = Int32(XML_READER_TYPE_ENTITY_REFERENCE.rawValue)

    private let maxDepth: Int
    private let backingData: NSData?
    private let stream: ZipEntryStream?
    private var pending = Data()
    private var pendingOffset = 0
    private var ioError: Error?
    private var reader: xmlTextReaderPtr?

    init(data: Data, maxDepth: Int = SheetLimits.default.maxXMLDepth) throws {
        guard data.count <= Int32.max else { throw SheetError.resourceLimitExceeded("XML part too large") }
        let bytes = NSData(data: data)
        self.maxDepth = maxDepth
        backingData = bytes
        stream = nil
        // libxml2 reads from `bytes` without copying; backingData keeps it alive until the reader is freed.
        reader = xmlReaderForMemory(
            bytes.bytes.assumingMemoryBound(to: CChar.self), Int32(bytes.length), nil, nil, Self.options)
        guard reader != nil else { throw SheetError.invalidXML("Cannot create XML reader") }
    }

    init(stream: ZipEntryStream, maxDepth: Int = SheetLimits.default.maxXMLDepth) throws {
        self.maxDepth = maxDepth
        backingData = nil
        self.stream = stream
        // Unretained: the reader is freed in deinit before self goes away, so the context never dangles.
        let context = Unmanaged.passUnretained(self).toOpaque()
        reader = xmlReaderForIO(
            { context, buffer, length in
                guard let context, let buffer, length > 0 else { return -1 }
                return Unmanaged<XMLStreamReader>.fromOpaque(context).takeUnretainedValue()
                    .fill(buffer, Int(length))
            }, nil, context, nil, nil, Self.options)
        guard reader != nil else { throw ioError ?? SheetError.invalidXML("Cannot create XML reader") }
    }

    deinit {
        // Free the reader FIRST: it may call back into self and reference stream/backingData until freed.
        if let reader {
            xmlFreeTextReader(reader)
        }
        stream?.close()
    }

    var scope: Scope {
        Scope(depth: xmlTextReaderDepth(reader), empty: xmlTextReaderIsEmptyElement(reader) == 1)
    }

    func next(_ names: Set<String>, in container: Scope? = nil) throws -> String? {
        if container?.empty == true { return nil }
        while try advance() {
            if let container, xmlTextReaderDepth(reader) <= container.depth { return nil }
            guard xmlTextReaderNodeType(reader) == Self.elementType,
                let name = xmlTextReaderConstLocalName(reader).map({ String(cString: $0) }),
                names.contains(name)
            else { continue }
            return name
        }
        return nil
    }

    subscript(attribute: String) -> String? {
        guard let ptr = xmlTextReaderGetAttribute(reader, attribute) else { return nil }
        defer { Self.freeXMLString(ptr) }
        return String(cString: ptr)
    }

    func text(maxBytes: Int = 4 * 1024 * 1024) throws -> String {
        guard xmlTextReaderNodeType(reader) == Self.elementType else {
            guard let ptr = xmlTextReaderConstValue(reader) else { return "" }
            let value = String(cString: ptr)
            guard value.utf8.count <= maxBytes else {
                throw SheetError.resourceLimitExceeded("XML text node exceeds \(maxBytes) bytes")
            }
            return value
        }
        let container = scope
        if container.empty { return "" }
        var result = ""
        var byteCount = 0
        while try advance() {
            if xmlTextReaderDepth(reader) <= container.depth { break }
            let nodeType = xmlTextReaderNodeType(reader)
            guard nodeType == Self.textType || nodeType == Self.cdataType
                || nodeType == Self.significantWhitespaceType || nodeType == Self.whitespaceType,
                let ptr = xmlTextReaderConstValue(reader)
            else { continue }
            let part = String(cString: ptr)
            byteCount += part.utf8.count
            guard byteCount <= maxBytes else {
                throw SheetError.resourceLimitExceeded("XML text exceeds \(maxBytes) bytes")
            }
            result += part
        }
        return result
    }

    func richText() throws -> String {
        let container = scope
        var result = ""
        while let name = try next(["t", "rPh"], in: container) {
            if name == "t" {
                result += try text()
            } else {
                _ = try next([], in: scope)
            }
        }
        return result
    }

    private static func freeXMLString(_ ptr: UnsafeMutablePointer<xmlChar>) {
        var deallocator: xmlFreeFunc?
        xmlMemGet(&deallocator, nil, nil, nil)
        if let deallocator {
            deallocator(ptr)
        } else {
            free(ptr)
        }
    }

    private func advance() throws -> Bool {
        let status = xmlTextReaderRead(reader)
        if status <= 0, let ioError { throw ioError }
        guard status >= 0 else { throw SheetError.invalidXML("Malformed XML") }
        guard status == 1 else { return false }
        try validateNode()
        return true
    }

    private func validateNode() throws {
        switch xmlTextReaderNodeType(reader) {
        case Self.doctypeType, Self.entityRefType:
            throw SheetError.invalidXML("DTD and entity references are not allowed")
        case Self.elementType:
            guard Int(xmlTextReaderDepth(reader)) <= maxDepth else {
                throw SheetError.resourceLimitExceeded("XML nesting exceeds \(maxDepth) levels")
            }
        default:
            break
        }
    }

    private func fill(_ buffer: UnsafeMutablePointer<CChar>, _ length: Int) -> Int32 {
        do {
            while pendingOffset >= pending.count {
                guard let chunk = try stream?.readNextChunk() else { return 0 }
                pending = chunk
                pendingOffset = 0
            }
            let count = min(length, pending.count - pendingOffset)
            let start = pending.startIndex + pendingOffset
            pending.copyBytes(
                to: UnsafeMutableRawPointer(buffer).assumingMemoryBound(to: UInt8.self),
                from: start..<start + count)
            pendingOffset += count
            return Int32(count)
        } catch {
            ioError = error
            return -1
        }
    }
}
