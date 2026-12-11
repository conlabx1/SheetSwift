# SheetSwift

[![](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fconlabx1%2FSheetSwift%2Fbadge%3Ftype%3Dswift-versions)](https://swiftpackageindex.com/conlabx1/SheetSwift) [![](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fconlabx1%2FSheetSwift%2Fbadge%3Ftype%3Dplatforms)](https://swiftpackageindex.com/conlabx1/SheetSwift)

애플 플랫폼에서 XLSX와 CSV를 읽고 쓰는 Swift 패키지입니다. 외부 의존성이 없고 MPL-2.0으로 배포합니다.

| | SheetSwift | [CoreXLSX](https://github.com/CoreOffice/CoreXLSX) |
|---|---|---|
| XLSX | 읽기·쓰기 (스트리밍 지원) | 읽기 전용 |
| CSV / CP949 | 읽기·쓰기 (UTF-8, CP949) | 미지원 |
| 서드파티 의존성 | 없음 (`zlib`, `libxml2`, CoreFoundation) | `ZIPFoundation`, `XMLCoder` |
| 지원 플랫폼 | macOS 13+, iOS 16+, watchOS 9+ | Apple 플랫폼, Linux |

## 개요

SheetSwift는 시스템에 들어 있는 `zlib`, `libxml2`, CoreFoundation만 사용합니다. 대용량 파일은 행 단위 스트리밍으로 읽고 쓸 수 있고, 신뢰할 수 없는 파일을 열 때를 대비해 보안 상한(`SheetLimits`)을 둡니다.

## 지원 환경

- macOS 13 이상, iOS 16 이상, watchOS 9 이상
- Swift 5.10 이상 (Swift 6 엄격한 동시성 검사 통과, 값 타입·오류·옵션·`XLSXWorkbook`은 `Sendable`이며 순차 스트림 라이터는 단일 스레드 전용)
- 외부 패키지 0개

## 설치

```swift
.package(url: "https://github.com/conlabx1/SheetSwift.git", from: "1.1.1")
```

## CSV 사용법

기존 버전과의 호환성을 유지하고 CSV를 다시 읽을 때 원래 필드 값을 보존하기 위해 `formulaEscaping`의 기본값은 `.none`입니다. 신뢰할 수 없는 데이터를 스프레드시트 앱으로 내보낼 때는 `.owasp` 또는 `.owaspAllowNumbers`를 사용하세요. `.owaspAllowNumbers`는 `-42.5`처럼 부호가 있는 십진수를 그대로 둡니다.

```swift
import SheetSwift

// UTF-8(BOM 유무와 상관없이), CP949, 구분자(`,`, `;`, `\t`)를 자동으로 감지합니다.
let rows = try CSV.read(from: url)

// CP949를 명시해서 읽고 씁니다. strict는 표현할 수 없는 문자에서 오류를 던지고, lossy는 `?`로 바꿉니다.
let cp949Rows = try CSV.read(from: url, options: CSVReadOptions(encoding: .cp949))
try CSV.write(rows, to: outURL, options: CSVWriteOptions(encoding: .utf8WithBOM))
try CSV.write(rows, to: cp949URL, options: CSVWriteOptions(encoding: .cp949, cp949Mode: .lossy))

// 스트리밍: 메모리 사용량이 일정합니다. `false`를 돌려주면 중간에 멈춥니다.
try CSV.forEachRow(in: url) { row in
    print(row)
    return true
}

try CSV.write(rows, to: safeURL, options: CSVWriteOptions(formulaEscaping: .owaspAllowNumbers))
```

## XLSX 읽기

```swift
let workbook = try XLSXWorkbook(url: url)
print(workbook.sheetNames)

try workbook.forEachRow(in: workbook.sheetNames[0]) { cells in
    for cell in cells {
        switch cell {
        case .string(let s): print(s)
        case .int(let n): print(n)
        case .double(let d): print(d)
        case .bool(let b): print(b)
        case .date(let date): print(date)
        case .time(let seconds): print(seconds)
        case .empty: break
        }
    }
    return true
}
```

## XLSX 쓰기

```swift
// 메모리에서 한 번에 쓰기: 기본값은 sharedStrings이고, 날짜는 Excel 날짜 일련번호와 numFmt로 저장합니다.
let sheet = XLSXSheet(
    name: "Report",
    headers: ["Item", "Amount", "Created"],
    rows: [
        [.string("Alpha"), .int(1200), .date(Date())],
        [.string("Beta"), .double(45.5), .time(9 * 3600 + 30 * 60)],
    ],
    freezeTopRow: true,
    autoFilter: true
)
try XLSXWriter.write([sheet], to: outURL)

// 대용량 스트리밍 쓰기: 기본값은 inlineStrings이며 디스크에 바로 쓰므로 행 메모리를 일정하게 유지합니다.
let stream = try XLSXStreamWriter(to: largeURL)
try stream.beginSheet(name: "Data", headers: ["ID", "Score"])
for i in 1...100_000 {
    try stream.writeRow([.int(i), .double(Double(i) * 0.5)])
}
try stream.finish()
```

## 보안 상한과 방어 항목

| 프리셋 | 용도 | maxEntries | maxEntryBytes | maxStreamedSheet | maxTotal | maxRatio | maxXMLDepth |
|---|---|---|---|---|---|---|---|
| `SheetLimits.default` | 일반적인 파일에 맞춘 기본 상한 | 4,096 | 64 MiB | 512 MiB | 512 MiB | 100x (>= 1 MiB) | 64 |
| `SheetLimits.strict` | 사용자가 올린 파일처럼 신뢰할 수 없는 입력 | 512 | 16 MiB | 64 MiB | 64 MiB | 50x (>= 256 KiB) | 32 |
| `SheetLimits.largeFile` | 신뢰할 수 있는 대용량 파일 | 16,384 | 256 MiB | 2 GiB | 2 GiB | 150x (>= 1 MiB) | 64 |

읽을 때 적용하는 방어 항목은 다음과 같습니다.

- Zip 폭탄: 전체 해제 크기, 항목별 크기, 항목 수, 압축률에 상한을 둡니다.
- Zip64 범위를 검사하고, 겹치는 로컬 항목과 중복 경로를 거부합니다.
- ZIP 항목 이름과 `_rels` 대상 경로에 들어 있는 경로 탈출(`../`)을 거부합니다.
- XML의 DTD와 외부 엔티티를 거부하고(XXE 차단), 중첩 깊이에 상한을 둡니다.

CSV 내보내기는 기존 버전과의 호환성을 위해 `formulaEscaping`의 기본값을 `.none`으로 유지합니다. 신뢰할 수 없는 데이터를 스프레드시트 앱으로 내보낼 때는 수식 인젝션 위험을 줄이도록 `.owasp` 또는 `.owaspAllowNumbers`를 지정하세요.

자세한 위협 모델은 [SECURITY.md](SECURITY.md)에 적었습니다.

## 라이선스

Mozilla Public License 2.0으로 배포합니다. 전문은 [LICENSE](LICENSE)에 있습니다.
