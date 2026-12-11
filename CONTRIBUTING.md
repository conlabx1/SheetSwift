# Contributing

Thanks for helping improve SheetSwift.

## Before you open a pull request

Run these checks locally. CI runs the same commands.

```sh
swift test
swift test --sanitize=thread
swift build -Xswiftc -strict-concurrency=complete
xcrun swift format lint --recursive --configuration .swift-format Sources Tests
```

The fuzz tests use fixed seeds and run 1,000 iterations per test by default.
Set `SHEETSWIFT_FUZZ_ITERATIONS` to a positive integer to change the count.

## Guidelines

- Keep changes small and focused. One concern per pull request.
- No new dependencies. Only system `zlib`, `libxml2` and CoreFoundation.
- Every behavior change needs a test that fails without the change.
- No leaks: close file handles and free C buffers on every path, including errors.
- Public value types, errors, options, and `XLSXWorkbook` must stay `Sendable`.
- Parsing code must respect `SheetLimits`. Never trust sizes or offsets read from the input.
- Include the MPL-2.0 Exhibit A license header at the top of every new Swift file.

## Copyright and contributor license

SheetSwift is copyright (c) 2026 Sooho Jang and licensed under MPL-2.0.

By submitting a contribution, you grant Sooho Jang (the sole copyright holder) a perpetual, worldwide, non-exclusive license to use, modify, sublicense, and distribute your contribution under both MPL-2.0 and separate commercial terms without restricting your right to use your own contribution.

You confirm that you have the right to submit the contribution under these terms.
