// swift-tools-version: 5.10

// Copyright (c) 2026 Sooho Jang
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// SPDX-License-Identifier: MPL-2.0

import PackageDescription

let package = Package(
    name: "SheetSwift",
    platforms: [.macOS(.v13), .iOS(.v16), .watchOS(.v9)],
    products: [
        .library(name: "SheetSwift", targets: ["SheetSwift"])
    ],
    targets: [
        .target(
            name: "SheetSwift",
            linkerSettings: [.linkedLibrary("z"), .linkedLibrary("xml2")]
        ),
        .testTarget(name: "SheetSwiftTests", dependencies: ["SheetSwift"], resources: [.copy("Fixtures")]),
    ]
)
