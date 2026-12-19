import Foundation
import AppKit
import Combine

// MARK: - Models

public struct FinderTemplateItem: Identifiable, Hashable, Sendable {
    public var id: String { name }
    public let name: String
    public let path: String
    public let fileExtension: String
    public let sizeBytes: Int64
    public let isBuiltIn: Bool

    public init(name: String, path: String, fileExtension: String, sizeBytes: Int64, isBuiltIn: Bool) {
        self.name = name
        self.path = path
        self.fileExtension = fileExtension
        self.sizeBytes = sizeBytes
        self.isBuiltIn = isBuiltIn
    }
}

/// Persisted right-click menu customization stored in `~/.kktool/finder_menu_prefs.json`
/// (separate from `finder_config.json` so `SettingsStore.syncFinderMirror()` never clobbers it).
public struct FinderMenuPreferences: Codable, Equatable, Sendable {
    public var quickActionsInSubmenu: Bool = false
    public var showOpenTerminal: Bool = true
    public var showOpenEditor: Bool = true
    public var showCopyPath: Bool = true
    public var showCopyName: Bool = true
    public var showToggleHidden: Bool = true
    public var showOnExternalVolumes: Bool = true
    public var preferredTerminalBundleID: String = "auto"
    public var preferredEditorBundleID: String = "auto"
    public var useLocalizedDefaultFilename: Bool = true

    public init(
        quickActionsInSubmenu: Bool = false,
        showOpenTerminal: Bool = true,
        showOpenEditor: Bool = true,
        showCopyPath: Bool = true,
        showCopyName: Bool = true,
        showToggleHidden: Bool = true,
        showOnExternalVolumes: Bool = true,
        preferredTerminalBundleID: String = "auto",
        preferredEditorBundleID: String = "auto",
        useLocalizedDefaultFilename: Bool = true
    ) {
        self.quickActionsInSubmenu = quickActionsInSubmenu
        self.showOpenTerminal = showOpenTerminal
        self.showOpenEditor = showOpenEditor
        self.showCopyPath = showCopyPath
        self.showCopyName = showCopyName
        self.showToggleHidden = showToggleHidden
        self.showOnExternalVolumes = showOnExternalVolumes
        self.preferredTerminalBundleID = preferredTerminalBundleID
        self.preferredEditorBundleID = preferredEditorBundleID
        self.useLocalizedDefaultFilename = useLocalizedDefaultFilename
    }
}

public struct FinderAppOption: Identifiable, Hashable, Sendable {
    public var id: String { bundleID }
    public let bundleID: String
    public let name: String
}

// MARK: - Pure-Swift Minimal Valid ZIP + OOXML Generator

public enum OOXMLTemplateGenerator {
    /// Generates a valid minimal `.docx` OOXML ZIP archive.
    public static func makeDocxData() -> Data {
        let contentTypes = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
          <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
          <Default Extension="xml" ContentType="application/xml"/>
          <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
        </Types>
        """

        let rootRels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
        </Relationships>
        """

        let docRels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"/>
        """

        let documentXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
          <w:body>
            <w:p/>
            <w:sectPr>
              <w:pgSz w:w="11906" w:h="16838"/>
              <w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440" w:header="708" w:footer="708" w:gutter="0"/>
            </w:sectPr>
          </w:body>
        </w:document>
        """

        return buildStoredZip(entries: [
            ("[Content_Types].xml", Data(contentTypes.utf8)),
            ("_rels/.rels", Data(rootRels.utf8)),
            ("word/document.xml", Data(documentXML.utf8)),
            ("word/_rels/document.xml.rels", Data(docRels.utf8))
        ])
    }

    /// Generates a valid minimal `.xlsx` OOXML ZIP archive.
    public static func makeXlsxData() -> Data {
        let contentTypes = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
          <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
          <Default Extension="xml" ContentType="application/xml"/>
          <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
          <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
          <Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>
        </Types>
        """

        let rootRels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>
        </Relationships>
        """

        let workbookXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
          <sheets>
            <sheet name="Sheet1" sheetId="1" r:id="rId1"/>
          </sheets>
        </workbook>
        """

        let workbookRels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>
          <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>
        </Relationships>
        """

        let sheet1XML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
          <sheetData/>
        </worksheet>
        """

        let stylesXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
          <fonts count="1"><font><sz val="11"/><name val="Calibri"/></font></fonts>
          <fills count="1"><fill><patternFill patternType="none"/></fill></fills>
          <borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>
          <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
          <cellXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/></cellXfs>
        </styleSheet>
        """

        return buildStoredZip(entries: [
            ("[Content_Types].xml", Data(contentTypes.utf8)),
            ("_rels/.rels", Data(rootRels.utf8)),
            ("xl/workbook.xml", Data(workbookXML.utf8)),
            ("xl/_rels/workbook.xml.rels", Data(workbookRels.utf8)),
            ("xl/worksheets/sheet1.xml", Data(sheet1XML.utf8)),
            ("xl/styles.xml", Data(stylesXML.utf8))
        ])
    }

    /// Generates a valid minimal `.pptx` OOXML ZIP archive.
    public static func makePptxData() -> Data {
        let contentTypes = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
          <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
          <Default Extension="xml" ContentType="application/xml"/>
          <Override PartName="/ppt/presentation.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml"/>
          <Override PartName="/ppt/slides/slide1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slide+xml"/>
          <Override PartName="/ppt/slideLayouts/slideLayout1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slideLayout+xml"/>
          <Override PartName="/ppt/slideMasters/slideMaster1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slideMaster+xml"/>
          <Override PartName="/ppt/theme/theme1.xml" ContentType="application/vnd.openxmlformats-officedocument.theme+xml"/>
        </Types>
        """

        let rootRels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="ppt/presentation.xml"/>
        </Relationships>
        """

        let presentationXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <p:presentation xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">
          <p:sldMasterIdLst>
            <p:sldMasterId id="2147483648" r:id="rId1"/>
          </p:sldMasterIdLst>
          <p:sldIdLst>
            <p:sldId id="256" r:id="rId2"/>
          </p:sldIdLst>
          <p:sldSz cx="12192000" cy="6858000"/>
          <p:notesSz cx="6858000" cy="9144000"/>
        </p:presentation>
        """

        let presentationRels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster" Target="slideMasters/slideMaster1.xml"/>
          <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide" Target="slides/slide1.xml"/>
        </Relationships>
        """

        let slide1XML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <p:sld xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">
          <p:cSld>
            <p:spTree>
              <p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>
              <p:grpSpPr/>
            </p:spTree>
          </p:cSld>
          <p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr>
        </p:sld>
        """

        let slide1Rels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout" Target="../slideLayouts/slideLayout1.xml"/>
        </Relationships>
        """

        let layout1XML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <p:sldLayout xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" type="blank">
          <p:cSld name="Blank">
            <p:spTree>
              <p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>
              <p:grpSpPr/>
            </p:spTree>
          </p:cSld>
          <p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr>
        </p:sldLayout>
        """

        let layout1Rels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster" Target="../slideMasters/slideMaster1.xml"/>
        </Relationships>
        """

        let master1XML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <p:sldMaster xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">
          <p:cSld>
            <p:bg><p:bgPr><a:solidFill><a:srgbClr val="FFFFFF"/></a:solidFill><a:effectLst/></p:bgPr></p:bg>
            <p:spTree>
              <p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>
              <p:grpSpPr/>
            </p:spTree>
          </p:cSld>
          <p:clrMap bg1="lt1" tx1="dk1" bg2="lt2" tx2="dk2" accent1="accent1" accent2="accent2" accent3="accent3" accent4="accent4" accent5="accent5" accent6="accent6" hlink="hlink" folHlink="folHlink"/>
          <p:sldLayoutIdLst>
            <p:sldLayoutId id="2147483649" r:id="rId1"/>
          </p:sldLayoutIdLst>
        </p:sldMaster>
        """

        let master1Rels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout" Target="../slideLayouts/slideLayout1.xml"/>
          <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme" Target="../theme/theme1.xml"/>
        </Relationships>
        """

        let theme1XML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <a:theme xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" name="Office Theme">
          <a:themeElements>
            <a:clrScheme name="Office">
              <a:dk1><a:sysClr val="windowText" lastClr="000000"/></a:dk1>
              <a:lt1><a:sysClr val="window" lastClr="FFFFFF"/></a:lt1>
              <a:dk2><a:srgbClr val="44546A"/></a:dk2>
              <a:lt2><a:srgbClr val="E7E6E6"/></a:lt2>
              <a:accent1><a:srgbClr val="2563EB"/></a:accent1>
              <a:accent2><a:srgbClr val="ED7D31"/></a:accent2>
              <a:accent3><a:srgbClr val="A5A5A5"/></a:accent3>
              <a:accent4><a:srgbClr val="FFC000"/></a:accent4>
              <a:accent5><a:srgbClr val="5B9BD5"/></a:accent5>
              <a:accent6><a:srgbClr val="70AD47"/></a:accent6>
              <a:hlink><a:srgbClr val="0563C1"/></a:hlink>
              <a:folHlink><a:srgbClr val="954F72"/></a:folHlink>
            </a:clrScheme>
            <a:fontScheme name="Office">
              <a:majorFont><a:latin typeface="Calibri"/><a:ea typeface=""/><a:cs typeface=""/></a:majorFont>
              <a:minorFont><a:latin typeface="Calibri"/><a:ea typeface=""/><a:cs typeface=""/></a:minorFont>
            </a:fontScheme>
            <a:fmtScheme name="Office">
              <a:fillStyleLst><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:fillStyleLst>
              <a:lnStyleLst><a:ln w="6350"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln><a:ln w="12700"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln><a:ln w="19050"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln></a:lnStyleLst>
              <a:effectStyleLst><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle></a:effectStyleLst>
              <a:bgFillStyleLst><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:bgFillStyleLst>
            </a:fmtScheme>
          </a:themeElements>
        </a:theme>
        """

        return buildStoredZip(entries: [
            ("[Content_Types].xml", Data(contentTypes.utf8)),
            ("_rels/.rels", Data(rootRels.utf8)),
            ("ppt/presentation.xml", Data(presentationXML.utf8)),
            ("ppt/_rels/presentation.xml.rels", Data(presentationRels.utf8)),
            ("ppt/slides/slide1.xml", Data(slide1XML.utf8)),
            ("ppt/slides/_rels/slide1.xml.rels", Data(slide1Rels.utf8)),
            ("ppt/slideLayouts/slideLayout1.xml", Data(layout1XML.utf8)),
            ("ppt/slideLayouts/_rels/slideLayout1.xml.rels", Data(layout1Rels.utf8)),
            ("ppt/slideMasters/slideMaster1.xml", Data(master1XML.utf8)),
            ("ppt/slideMasters/_rels/slideMaster1.xml.rels", Data(master1Rels.utf8)),
            ("ppt/theme/theme1.xml", Data(theme1XML.utf8))
        ])
    }

    // MARK: - Pure-Swift Standard ZIP Writer (STORED method 0 + IEEE 802.3 CRC32)

    private struct CentralRecord {
        let nameData: Data
        let crc32: UInt32
        let size: UInt32
        let localOffset: UInt32
    }

    public static func buildStoredZip(entries: [(String, Data)]) -> Data {
        var archive = Data()
        var records: [CentralRecord] = []

        for (name, payload) in entries {
            let nameData = Data(name.utf8)
            let crc = computeCRC32(payload)
            let size = UInt32(payload.count)
            let offset = UInt32(archive.count)

            // Local file header (30 bytes + filename)
            appendUInt32(&archive, 0x04034B50) // Signature
            appendUInt16(&archive, 20)         // Version needed (2.0)
            appendUInt16(&archive, 0x0800)     // UTF-8 filename flag
            appendUInt16(&archive, 0)          // Compression method: 0 (STORED)
            appendUInt16(&archive, 0)          // Mod time
            appendUInt16(&archive, 0x5821)     // Mod date (2024-01-01)
            appendUInt32(&archive, crc)
            appendUInt32(&archive, size)
            appendUInt32(&archive, size)
            appendUInt16(&archive, UInt16(nameData.count))
            appendUInt16(&archive, 0)          // Extra length
            archive.append(nameData)
            archive.append(payload)

            records.append(CentralRecord(nameData: nameData, crc32: crc, size: size, localOffset: offset))
        }

        let centralOffset = UInt32(archive.count)

        for rec in records {
            // Central directory header (46 bytes + filename)
            appendUInt32(&archive, 0x02014B50) // Signature
            appendUInt16(&archive, 20)         // Version made by
            appendUInt16(&archive, 20)         // Version needed
            appendUInt16(&archive, 0x0800)     // UTF-8 flag
            appendUInt16(&archive, 0)          // Compression method: 0 (STORED)
            appendUInt16(&archive, 0)          // Mod time
            appendUInt16(&archive, 0x5821)     // Mod date
            appendUInt32(&archive, rec.crc32)
            appendUInt32(&archive, rec.size)
            appendUInt32(&archive, rec.size)
            appendUInt16(&archive, UInt16(rec.nameData.count))
            appendUInt16(&archive, 0)          // Extra length
            appendUInt16(&archive, 0)          // Comment length
            appendUInt16(&archive, 0)          // Disk number
            appendUInt16(&archive, 0)          // Internal attrs
            appendUInt32(&archive, 0)          // External attrs
            appendUInt32(&archive, rec.localOffset)
            archive.append(rec.nameData)
        }

        let centralSize = UInt32(archive.count) - centralOffset

        // End of Central Directory (22 bytes)
        appendUInt32(&archive, 0x06054B50)
        appendUInt16(&archive, 0)
        appendUInt16(&archive, 0)
        appendUInt16(&archive, UInt16(records.count))
        appendUInt16(&archive, UInt16(records.count))
        appendUInt32(&archive, centralSize)
        appendUInt32(&archive, centralOffset)
        appendUInt16(&archive, 0)

        return archive
    }

    private static let crcTable: [UInt32] = {
        (0..<256).map { idx -> UInt32 in
            var c = UInt32(idx)
            for _ in 0..<8 {
                if (c & 1) != 0 {
                    c = 0xEDB88320 ^ (c >> 1)
                } else {
                    c >>= 1
                }
            }
            return c
        }
    }()

    private static func computeCRC32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            let idx = Int((crc ^ UInt32(byte)) & 0xFF)
            crc = crcTable[idx] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }

    private static func appendUInt16(_ data: inout Data, _ value: UInt16) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    private static func appendUInt32(_ data: inout Data, _ value: UInt32) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }
}

// MARK: - FinderActionsModule

@MainActor
public final class FinderActionsModule: ObservableObject, @preconcurrency KKModule {
    public let id: String = KKModuleID.finder
    public let name: String = "访达右键模板"
    public let icon: String = "folder.badge.plus"

    @Published public private(set) var isRunning: Bool = false
    @Published public private(set) var templates: [FinderTemplateItem] = []
    @Published public var menuPreferences: FinderMenuPreferences = FinderMenuPreferences() {
        didSet {
            guard isPrefsLoaded, menuPreferences != oldValue else { return }
            saveMenuPreferences(menuPreferences)
        }
    }
    @Published public private(set) var finderLiveConnected: Bool = false

    public static let finderActionNotification = Notification.Name("com.kang.kktool.finderAction")
    public static let finderPrefsChangedNotification = Notification.Name("com.kang.kktool.finderPrefsChanged")
    public nonisolated static let finderExtensionBundleID = "com.kang.kktool.findersync"

    public static var menuPrefsURL: URL {
        SettingsStore.kkToolDir.appendingPathComponent("finder_menu_prefs.json")
    }

    public static let builtInTemplateNames: [String] = [
        "Document.docx",
        "Spreadsheet.xlsx",
        "Presentation.pptx",
        "Text.txt",
        "Note.md"
    ]

    private var isPrefsLoaded: Bool = false
    private var pickerContextDirectory: String?
    private var isObservingDistributedIPC: Bool = false
    private var recentRequestIDs: [String: Date] = [:]
    private var templatesDirCancellable: AnyCancellable?

    /// Count of `activateFileViewerSelecting` invocations (used for unit-test regression verification).
    public private(set) var activateFileViewerCallCount: Int = 0
    /// Optional unit-test seam to intercept `NSWorkspace.shared.activateFileViewerSelecting` without popping Finder windows.
    public var fileViewerRevealOverride: (([URL]) -> Void)?

    public nonisolated static func parseRevealFlag(_ rawValue: Any?) -> Bool {
        guard let rawValue else { return false }
        if let s = rawValue as? String {
            let normalized = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return normalized == "true" || normalized == "1"
        }
        if let num = rawValue as? NSNumber {
            if CFGetTypeID(num) == CFBooleanGetTypeID() {
                return num.boolValue
            }
            return false
        }
        if let b = rawValue as? Bool {
            return b
        }
        return false
    }

    public init() {
        self.menuPreferences = Self.loadMenuPreferences()
        self.isPrefsLoaded = true
        ensureDefaultTemplates()
        refreshTemplates()
    }

    deinit {
        DistributedNotificationCenter.default().removeObserver(self)
    }

    // MARK: - Menu Preferences Persistence

    private static func loadMenuPreferences() -> FinderMenuPreferences {
        guard let data = try? Data(contentsOf: menuPrefsURL),
              let decoded = try? JSONDecoder().decode(FinderMenuPreferences.self, from: data) else {
            return FinderMenuPreferences()
        }
        return decoded
    }

    public func saveMenuPreferences(_ prefs: FinderMenuPreferences) {
        let parent = Self.menuPrefsURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(prefs) {
            try? data.write(to: Self.menuPrefsURL, options: .atomic)
        }
        DistributedNotificationCenter.default().postNotificationName(
            Self.finderPrefsChangedNotification,
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )
    }

    // MARK: - Live Finder Extension Connection & Self-Healing

    /// Counts running `com.kang.kktool.findersync.<UUID>` XPC worker processes
    /// actively hosted inside `Finder`'s launchd domain (`launchctl print "pid/<FinderPID>"`).
    public nonisolated static func finderExtensionProcessCount() -> Int {
        let uid = String(getuid())
        let pgrep = runProcess("/usr/bin/pgrep", args: ["-xU", uid, "Finder"])
        let finderPID = pgrep.stdout
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty })
        guard let finderPID, !finderPID.isEmpty else { return 0 }

        let printed = runProcess("/bin/launchctl", args: ["print", "pid/\(finderPID)"])
        let lines = printed.stdout.components(separatedBy: .newlines)
        let prefix = "\(finderExtensionBundleID)."
        var count = 0
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.contains(prefix) else { continue }
            let tokens = trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard tokens.count >= 3,
                  let pid = Int(tokens[0]), pid > 0,
                  tokens[1] == "-",
                  tokens[2].hasPrefix(prefix) else {
                continue
            }
            count += 1
        }
        return count
    }

    public nonisolated static func isConnectedToFinder() -> Bool {
        finderExtensionProcessCount() > 0
    }

    public func refreshFinderConnectionStatus() {
        Task {
            let connected = await Task.detached(priority: .utility) {
                Self.isConnectedToFinder()
            }.value
            self.finderLiveConnected = connected
        }
    }

    /// Deterministically reconnects `kkToolFinder.appex` to `Finder` using a clean
    /// `ignore -> use` election transition (without ever needing `killall Finder`),
    /// and unregisters any duplicate non-`/Applications` build copy.
    @discardableResult
    public func reconnectFinderExtension() async -> Bool {
        let installedAppex = "/Applications/kkTools.app/Contents/PlugIns/kkToolsFinder.appex"
        let connected = await Task.detached(priority: .utility) { () -> Bool in
            // Remove any duplicate build-folder or legacy kkTool.app registrations so pkd only sees /Applications/kkTools.app
            let dupCheck = Self.runProcess("/usr/bin/pluginkit", args: ["-m", "-D", "-v", "-i", Self.finderExtensionBundleID])
            for line in dupCheck.stdout.components(separatedBy: .newlines) {
                if let range = line.range(of: "/") {
                    let path = String(line[range.lowerBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if (path.hasSuffix("kkToolsFinder.appex") || path.hasSuffix("kkToolFinder.appex")) && path != installedAppex {
                        _ = Self.runProcess("/usr/bin/pluginkit", args: ["-r", path])
                    }
                }
            }

            if FileManager.default.fileExists(atPath: installedAppex) {
                _ = Self.runProcess("/usr/bin/pluginkit", args: ["-a", installedAppex])
            }

            for _ in 0..<3 {
                _ = Self.runProcess("/usr/bin/pkill", args: ["-f", "kkToolFinder.appex/Contents/MacOS/kkToolFinder"])
                _ = Self.runProcess("/usr/bin/pkill", args: ["-f", "kkToolsFinder.appex/Contents/MacOS/kkToolsFinder"])
                _ = Self.runProcess("/usr/bin/pluginkit", args: ["-e", "ignore", "-i", Self.finderExtensionBundleID])
                try? await Task.sleep(nanoseconds: 350_000_000)
                _ = Self.runProcess("/usr/bin/pluginkit", args: ["-e", "use", "-i", Self.finderExtensionBundleID])
                try? await Task.sleep(nanoseconds: 900_000_000)
                if Self.finderExtensionProcessCount() == 1 {
                    return true
                }
            }
            return Self.finderExtensionProcessCount() > 0
        }.value

        self.finderLiveConnected = connected
        return connected
    }

    private nonisolated static func runProcess(_ path: String, args: [String]) -> (exitCode: Int32, stdout: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = args
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        do {
            try proc.run()
        } catch {
            try? outPipe.fileHandleForReading.close()
            try? outPipe.fileHandleForWriting.close()
            try? errPipe.fileHandleForReading.close()
            try? errPipe.fileHandleForWriting.close()
            return (-1, "")
        }

        try? outPipe.fileHandleForWriting.close()
        try? errPipe.fileHandleForWriting.close()

        let outHandle = outPipe.fileHandleForReading
        let errHandle = errPipe.fileHandleForReading
        var outData = Data()
        let group = DispatchGroup()

        group.enter()
        DispatchQueue.global(qos: .utility).async {
            outData = outHandle.readDataToEndOfFile()
            try? outHandle.close()
            group.leave()
        }

        group.enter()
        DispatchQueue.global(qos: .utility).async {
            _ = errHandle.readDataToEndOfFile()
            try? errHandle.close()
            group.leave()
        }

        proc.waitUntilExit()
        group.wait()
        return (proc.terminationStatus, String(data: outData, encoding: .utf8) ?? "")
    }

    // MARK: - Lifecycle

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        ensureDefaultTemplates()
        refreshTemplates()
        if !FileManager.default.fileExists(atPath: Self.menuPrefsURL.path) {
            saveMenuPreferences(menuPreferences)
        }
        SettingsStore.shared.syncFinderMirror()
        registerDistributedIPCObserver()

        // Non-blocking Finder connection check & self-healing when launched from /Applications/kkTool.app
        let runningFromApplications = Bundle.main.bundlePath.hasPrefix("/Applications/")
        Task {
            let connected = await Task.detached(priority: .utility) {
                Self.isConnectedToFinder()
            }.value
            self.finderLiveConnected = connected
            if !connected && runningFromApplications {
                let state = await PermissionHelper.queryFinderExtensionState()
                if state.installed && state.enabled {
                    _ = await self.reconnectFinderExtension()
                }
            }
        }

        templatesDirCancellable = SettingsStore.shared.$customTemplatesDir
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.ensureDefaultTemplates()
                self.refreshTemplates()
            }
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        templatesDirCancellable?.cancel()
        templatesDirCancellable = nil
        unregisterDistributedIPCObserver()
        SettingsStore.shared.syncFinderMirror()
    }

    private func registerDistributedIPCObserver() {
        guard !isObservingDistributedIPC else { return }
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleDistributedFinderNotification(_:)),
            name: Self.finderActionNotification,
            object: nil,
            suspensionBehavior: .deliverImmediately
        )
        isObservingDistributedIPC = true
    }

    private func unregisterDistributedIPCObserver() {
        guard isObservingDistributedIPC else { return }
        DistributedNotificationCenter.default().removeObserver(
            self,
            name: Self.finderActionNotification,
            object: nil
        )
        isObservingDistributedIPC = false
    }

    @objc private func handleDistributedFinderNotification(_ notification: Notification) {
        var params: [String: String] = [:]

        // 1. Primary sandbox-safe channel: JSON payload passed in `object` (`userInfo` is nil)
        if let jsonString = notification.object as? String,
           let data = jsonString.data(using: .utf8),
           let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for (k, v) in raw {
                if let s = v as? String {
                    params[k] = s
                } else if Self.parseRevealFlag(v) {
                    params[k] = "true"
                } else if let num = v as? NSNumber, CFGetTypeID(num) == CFBooleanGetTypeID() {
                    params[k] = "false"
                }
            }
        }

        // 2. Also accept userInfo dictionary for non-sandboxed callers / tests
        if let userInfo = notification.userInfo {
            for (k, v) in userInfo {
                guard let key = k as? String, params[key] == nil else { continue }
                if let val = v as? String {
                    params[key] = val
                } else if Self.parseRevealFlag(v) {
                    params[key] = "true"
                } else if let num = v as? NSNumber, CFGetTypeID(num) == CFBooleanGetTypeID() {
                    params[key] = "false"
                }
            }
        }

        guard !params.isEmpty else { return }
        if Thread.isMainThread {
            _ = handleFinderCommand(params: params)
        } else {
            DispatchQueue.main.async { [weak self] in
                _ = self?.handleFinderCommand(params: params)
            }
        }
    }

    // MARK: - Hotkeys & MCP Tools

    public var hotkeyActions: [KKHotkeyAction] {
        [
            KKHotkeyAction(
                id: "finder.newFile",
                title: "在当前访达目录新建文件",
                defaultKeyCode: KKKeyCode.n,
                defaultModifiers: KKModifiers.control | KKModifiers.option | KKModifiers.shift,
                handler: { [weak self] in
                    Task { @MainActor in
                        self?.showQuickNewFilePicker()
                    }
                }
            )
        ]
    }

    public var mcpTools: [KKMCPTool] {
        [
            KKMCPTool(
                name: "finder_new_file",
                description: "Create a new file (docx/xlsx/pptx/txt/md or custom template) or folder in the specified directory.",
                inputSchema: [
                    "type": "object",
                    "properties": [
                        "directory": ["type": "string", "description": "Target directory path"],
                        "filename": ["type": "string", "description": "Optional filename (e.g. 'Report.docx'); auto-deduplicates if exists"],
                        "template": ["type": "string", "description": "Optional template type: docx, xlsx, pptx, txt, md, folder, or a custom template name"],
                        "reveal": ["type": "boolean", "description": "Optional: reveal the created item in Finder (default: false)"]
                    ],
                    "required": ["directory"]
                ],
                isWriteOperation: true,
                handler: { [weak self] args in
                    guard let self else { throw KKError("FinderActionsModule unavailable") }
                    guard let directory = args["directory"] as? String, !directory.isEmpty else {
                        throw KKError("Missing required parameter: directory", code: -32602)
                    }
                    let filename = args["filename"] as? String
                    let template = (args["template"] as? String) ?? Self.inferTemplate(from: filename) ?? "txt"
                    let shouldReveal = Self.parseRevealFlag(args["reveal"])
                    let createdURL = try await MainActor.run {
                        try self.createNewFile(
                            in: directory,
                            template: template,
                            customFilename: filename,
                            revealInFinder: shouldReveal
                        )
                    }
                    return [
                        "created": true,
                        "path": createdURL.path,
                        "filename": createdURL.lastPathComponent,
                        "template": template,
                        "revealed": shouldReveal
                    ]
                }
            )
        ]
    }

    // MARK: - URL Routing (`kktool://finder?...`) & Shared IPC Dispatch

    public func handleURL(_ url: URL) -> Bool {
        let scheme = url.scheme?.lowercased() ?? ""
        guard (scheme == "kktool" || scheme == "kktools"),
              url.host?.lowercased() == "finder" else {
            return false
        }

        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return false
        }
        var params: [String: String] = [:]
        for item in components.queryItems ?? [] {
            if let value = item.value {
                params[item.name] = value
            }
        }
        return handleFinderCommand(params: params)
    }

    @discardableResult
    public func handleFinderCommand(params: [String: String]) -> Bool {
        if let requestID = params["id"], !requestID.isEmpty {
            let now = Date()
            recentRequestIDs = recentRequestIDs.filter { now.timeIntervalSince($0.value) < 10.0 }
            if recentRequestIDs[requestID] != nil {
                return true
            }
            recentRequestIDs[requestID] = now
        }

        let action = params["action"]?.lowercased() ?? ""
        switch action {
        case "newfile":
            guard let rawDir = params["dir"], !rawDir.isEmpty else { return false }
            let dir = NSString(string: rawDir).expandingTildeInPath
            let template = params["template"] ?? "Text.txt"
            let shouldReveal = Self.parseRevealFlag(params["reveal"])
            do {
                let created = try createNewFile(
                    in: dir,
                    template: template,
                    customFilename: params["filename"],
                    revealInFinder: shouldReveal
                )
                postHUD(title: "已新建 \(created.lastPathComponent)", subtitle: dir)
            } catch {
                postHUD(title: "新建文件失败", subtitle: error.localizedDescription)
            }
            return true

        case "terminal":
            guard let rawDir = params["dir"], !rawDir.isEmpty else { return false }
            let dir = NSString(string: rawDir).expandingTildeInPath
            openInTerminal(directory: dir)
            return true

        case "editor":
            guard let rawTarget = params["dir"] ?? params["path"], !rawTarget.isEmpty else { return false }
            let target = NSString(string: rawTarget).expandingTildeInPath
            let explicitApp = params["app"]
            openInEditor(path: target, preferredBundleID: explicitApp)
            return true

        case "copypath":
            guard let path = params["path"], !path.isEmpty else { return false }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(path, forType: .string)
            let count = path.components(separatedBy: .newlines).filter { !$0.isEmpty }.count
            let subtitle = count > 1 ? "共 \(count) 项路径" : URL(fileURLWithPath: path).lastPathComponent
            postHUD(title: "已复制路径", subtitle: subtitle)
            return true

        case "copyname":
            guard let name = params["name"], !name.isEmpty else { return false }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(name, forType: .string)
            let count = name.components(separatedBy: .newlines).filter { !$0.isEmpty }.count
            let subtitle = count > 1 ? "共 \(count) 个名称" : name
            postHUD(title: "已复制文件名", subtitle: subtitle)
            return true

        case "togglehidden":
            toggleHiddenFiles()
            return true

        case "manage", "settings":
            if let url = URL(string: "kktool://dashboard?tab=finder") {
                NSWorkspace.shared.open(url)
            }
            return true

        default:
            return false
        }
    }

    // MARK: - Starter Templates Seeding & Management

    public var templatesDirectoryURL: URL {
        URL(fileURLWithPath: SettingsStore.shared.customTemplatesDir, isDirectory: true)
    }

    public func ensureDefaultTemplates() {
        let dir = templatesDirectoryURL
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let defaults: [(String, () -> Data)] = [
            ("Document.docx", { OOXMLTemplateGenerator.makeDocxData() }),
            ("Spreadsheet.xlsx", { OOXMLTemplateGenerator.makeXlsxData() }),
            ("Presentation.pptx", { OOXMLTemplateGenerator.makePptxData() }),
            ("Text.txt", { Data() }),
            ("Note.md", { Data("# Untitled\n".utf8) })
        ]

        for (fileName, builder) in defaults {
            let target = dir.appendingPathComponent(fileName)
            if !fm.fileExists(atPath: target.path) {
                _ = try? PreservingFile.create(at: target) { try builder().write(to: $0) }
            }
        }
        SettingsStore.shared.syncFinderMirror()
    }

    private static func isTemplateFile(_ url: URL) -> Bool {
        guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { return false }
        return info.isRegularFile == true && info.isSymbolicLink != true
    }

    public func refreshTemplates() {
        let dir = templatesDirectoryURL
        let fm = FileManager.default
        let builtInSet = Set(Self.builtInTemplateNames)

        guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else {
            templates = []
            SettingsStore.shared.syncFinderTemplates([])
            return
        }

        let items: [FinderTemplateItem] = names
            .filter { !$0.hasPrefix(".") && Self.isTemplateFile(dir.appendingPathComponent($0)) }
            .sorted { a, b in
                let aBuilt = builtInSet.contains(a)
                let bBuilt = builtInSet.contains(b)
                if aBuilt != bBuilt { return aBuilt }
                return a.localizedCaseInsensitiveCompare(b) == .orderedAscending
            }
            .map { name in
                let url = dir.appendingPathComponent(name)
                let attrs = try? fm.attributesOfItem(atPath: url.path)
                let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
                return FinderTemplateItem(
                    name: name,
                    path: url.path,
                    fileExtension: url.pathExtension.lowercased(),
                    sizeBytes: size,
                    isBuiltIn: builtInSet.contains(name)
                )
            }

        templates = items
        SettingsStore.shared.syncFinderTemplates(items.map(\.name))
    }

    @discardableResult
    public func createBlankTemplate(filename: String, initialContent: String = "") throws -> FinderTemplateItem {
        ensureDefaultTemplates()
        let raw = filename.trimmingCharacters(in: .whitespacesAndNewlines)
        let sanitized = raw
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !sanitized.isEmpty, sanitized != ".", sanitized != "..", !sanitized.hasPrefix(".") else {
            throw KKError("请输入有效的模板文件名（例如 template.json 或 script.py）")
        }

        let dir = templatesDirectoryURL
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let dest = dir.appendingPathComponent(sanitized)
        let ext = dest.pathExtension.lowercased()
        let payload: Data
        if initialContent.isEmpty {
            switch ext {
            case "docx": payload = OOXMLTemplateGenerator.makeDocxData()
            case "xlsx": payload = OOXMLTemplateGenerator.makeXlsxData()
            case "pptx": payload = OOXMLTemplateGenerator.makePptxData()
            default: payload = Data()
            }
        } else {
            payload = Data(initialContent.utf8)
        }

        _ = try PreservingFile.create(at: dest) { try payload.write(to: $0) }
        refreshTemplates()

        if let created = templates.first(where: { $0.name == sanitized }) {
            return created
        }
        let attrs = try? fm.attributesOfItem(atPath: dest.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? Int64(payload.count)
        let builtInSet = Set(Self.builtInTemplateNames)
        return FinderTemplateItem(
            name: sanitized,
            path: dest.path,
            fileExtension: ext,
            sizeBytes: size,
            isBuiltIn: builtInSet.contains(sanitized)
        )
    }

    private func validateSafeSinglePathComponent(_ value: String, label: String) throws -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed != ".",
              trimmed != "..",
              !trimmed.contains("/"),
              !trimmed.contains("\\"),
              !trimmed.contains(".."),
              !trimmed.contains("\0") else {
            throw KKError("非法的\(label): \(value)")
        }
        return trimmed
    }

    private func verifyTemplateURLWithinTemplatesDir(_ url: URL) throws {
        let basePath = templatesDirectoryURL.resolvingSymlinksInPath().path
        let basePrefix = basePath.hasSuffix("/") ? basePath : basePath + "/"
        let resolvedPath = url.resolvingSymlinksInPath().path
        guard resolvedPath.hasPrefix(basePrefix) else {
            throw KKError("模板路径超出允许目录范围")
        }
    }

    public func addCustomTemplate(from sourceURL: URL) throws {
        ensureDefaultTemplates()
        guard Self.isTemplateFile(sourceURL), !sourceURL.lastPathComponent.hasPrefix(".") else {
            throw KKError("请选择普通模板文件")
        }
        let dest = templatesDirectoryURL.appendingPathComponent(sourceURL.lastPathComponent)
        if sourceURL.resolvingSymlinksInPath() == dest.resolvingSymlinksInPath() {
            refreshTemplates()
            return
        }
        let fm = FileManager.default
        _ = try PreservingFile.create(at: dest, numbered: true) { try fm.copyItem(at: sourceURL, to: $0) }
        refreshTemplates()
    }

    public func deleteTemplate(named name: String) throws {
        let safeName = try validateSafeSinglePathComponent(name, label: "模板名称")
        let target = templatesDirectoryURL.appendingPathComponent(safeName)
        try verifyTemplateURLWithinTemplatesDir(target)
        if FileManager.default.fileExists(atPath: target.path) {
            guard Self.isTemplateFile(target) else { throw KKError("只能删除普通模板文件") }
            try FileManager.default.removeItem(at: target)
        }
        refreshTemplates()
    }

    public func openTemplatesFolder() {
        ensureDefaultTemplates()
        NSWorkspace.shared.open(templatesDirectoryURL)
    }

    // MARK: - File Creation with Deduplication

    private func revealItemsInFinder(_ urls: [URL]) {
        activateFileViewerCallCount += 1
        if let override = fileViewerRevealOverride {
            override(urls)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        }
    }

    @discardableResult
    public func createNewFile(
        in directory: String,
        template: String,
        customFilename: String? = nil,
        revealInFinder: Bool = false
    ) throws -> URL {
        ensureDefaultTemplates()
        let fm = FileManager.default
        let expandedDir = NSString(string: directory).expandingTildeInPath
        let dirURL = URL(fileURLWithPath: expandedDir, isDirectory: true).standardizedFileURL
        var isDir: ObjCBool = false
        if !fm.fileExists(atPath: dirURL.path, isDirectory: &isDir) {
            do {
                try fm.createDirectory(at: dirURL, withIntermediateDirectories: true)
            } catch {
                throw Self.wrappedFileError(error, directory: dirURL.path)
            }
        } else if !isDir.boolValue {
            throw KKError("目标路径不是文件夹: \(directory)")
        }

        let normalized = try validateSafeSinglePathComponent(template, label: "模板名称")
        let lower = normalized.lowercased()

        // Folder creation
        if lower == "folder" || lower == "dir" || lower == "directory" {
            let baseName: String
            if let custom = customFilename, !custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                baseName = try validateSafeSinglePathComponent(custom, label: "文件夹名称")
            } else {
                baseName = "新建文件夹"
            }
            let dest = uniqueURL(in: dirURL, baseName: baseName, ext: nil)
            do {
                try fm.createDirectory(at: dest, withIntermediateDirectories: false)
            } catch {
                throw Self.wrappedFileError(error, directory: dirURL.path)
            }
            if revealInFinder {
                revealItemsInFinder([dest])
            }
            return dest
        }

        // Map shorthand template identifiers to canonical template filenames
        let resolvedTemplateFile: String
        switch lower {
        case "docx", "word": resolvedTemplateFile = "Document.docx"
        case "xlsx", "excel": resolvedTemplateFile = "Spreadsheet.xlsx"
        case "pptx", "ppt", "powerpoint": resolvedTemplateFile = "Presentation.pptx"
        case "txt", "text": resolvedTemplateFile = "Text.txt"
        case "md", "markdown": resolvedTemplateFile = "Note.md"
        default: resolvedTemplateFile = normalized
        }

        let templateURL = templatesDirectoryURL.appendingPathComponent(resolvedTemplateFile)
        try verifyTemplateURLWithinTemplatesDir(templateURL)
        let targetExt: String
        let desiredBaseName: String

        if let custom = customFilename, !custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let clean = try validateSafeSinglePathComponent(custom, label: "文件名")
            let customURL = URL(fileURLWithPath: clean)
            if !customURL.pathExtension.isEmpty {
                desiredBaseName = customURL.deletingPathExtension().lastPathComponent
                targetExt = customURL.pathExtension
            } else {
                desiredBaseName = clean
                targetExt = templateURL.pathExtension
            }
        } else {
            desiredBaseName = "Untitled"
            targetExt = templateURL.pathExtension.isEmpty ? "txt" : templateURL.pathExtension
        }

        let destURL = uniqueURL(
            in: dirURL,
            baseName: desiredBaseName,
            ext: targetExt.isEmpty ? nil : targetExt
        )

        do {
            if fm.fileExists(atPath: templateURL.path) {
                guard Self.isTemplateFile(templateURL) else { throw KKError("模板不是普通文件") }
                _ = try PreservingFile.create(at: destURL) { try fm.copyItem(at: templateURL, to: $0) }
            } else {
                guard Self.builtInTemplateNames.contains(resolvedTemplateFile) else {
                    throw KKError("找不到该模板，请刷新模板列表")
                }
                // Synthesize valid content if a built-in template file was missing
                let data: Data
                switch targetExt.lowercased() {
                case "docx": data = OOXMLTemplateGenerator.makeDocxData()
                case "xlsx": data = OOXMLTemplateGenerator.makeXlsxData()
                case "pptx": data = OOXMLTemplateGenerator.makePptxData()
                case "md": data = Data("# Untitled\n".utf8)
                default: data = Data()
                }
                _ = try PreservingFile.create(at: destURL) { try data.write(to: $0) }
            }
        } catch {
            throw Self.wrappedFileError(error, directory: dirURL.path)
        }

        if revealInFinder {
            revealItemsInFinder([destURL])
        }
        return destURL
    }

    private static func wrappedFileError(_ error: Error, directory: String) -> Error {
        let nsErr = error as NSError
        if nsErr.domain == NSCocoaErrorDomain && (nsErr.code == NSFileWriteNoPermissionError || nsErr.code == NSFileReadNoPermissionError)
            || (nsErr.domain == NSPOSIXErrorDomain && (nsErr.code == Int(EPERM) || nsErr.code == Int(EACCES))) {
            return KKError("无权写入 \(URL(fileURLWithPath: directory).lastPathComponent)，请在系统设置 → 隐私与安全性 → 文件与文件夹中授权 kkTools")
        }
        return error
    }

    private func uniqueURL(in dir: URL, baseName: String, ext: String?) -> URL {
        let fm = FileManager.default
        let makeCandidate: (Int) -> URL = { idx in
            let stem = (idx == 1) ? baseName : "\(baseName) \(idx)"
            if let ext, !ext.isEmpty {
                return dir.appendingPathComponent("\(stem).\(ext)")
            }
            return dir.appendingPathComponent(stem)
        }

        var counter = 1
        var candidate = makeCandidate(counter)
        while fm.fileExists(atPath: candidate.path) && counter < 9999 {
            counter += 1
            candidate = makeCandidate(counter)
        }
        return candidate
    }

    private static func inferTemplate(from filename: String?) -> String? {
        guard let filename, !filename.isEmpty else { return nil }
        let ext = URL(fileURLWithPath: filename).pathExtension.lowercased()
        switch ext {
        case "docx": return "docx"
        case "xlsx": return "xlsx"
        case "pptx": return "pptx"
        case "md": return "md"
        case "txt": return "txt"
        default: return nil
        }
    }

    // MARK: - Open in Terminal / Editor / Toggle Hidden Files

    private enum TerminalLaunchStyle {
        case openFolder
        case warpScheme
        case arguments((String) -> [String])
    }

    private struct TerminalDescriptor {
        let bundleID: String
        let name: String
        let launch: TerminalLaunchStyle
    }

    private static let terminalDescriptors: [TerminalDescriptor] = [
        TerminalDescriptor(bundleID: "com.mitchellh.ghostty", name: "Ghostty", launch: .openFolder),
        TerminalDescriptor(bundleID: "com.googlecode.iterm2", name: "iTerm2", launch: .openFolder),
        TerminalDescriptor(bundleID: "dev.warp.Warp-Stable", name: "Warp", launch: .warpScheme),
        TerminalDescriptor(bundleID: "com.github.wez.wezterm", name: "WezTerm", launch: .arguments { ["start", "--cwd", $0] }),
        TerminalDescriptor(bundleID: "net.kovidgoyal.kitty", name: "kitty", launch: .arguments { ["--directory", $0] }),
        TerminalDescriptor(bundleID: "org.alacritty", name: "Alacritty", launch: .arguments { ["--working-directory", $0] }),
        TerminalDescriptor(bundleID: "com.apple.Terminal", name: "终端", launch: .openFolder)
    ]

    public func installedTerminals() -> [FinderAppOption] {
        Self.terminalDescriptors.compactMap { desc in
            guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: desc.bundleID) != nil else { return nil }
            return FinderAppOption(bundleID: desc.bundleID, name: desc.name)
        }
    }

    public func detectedTerminalName() -> String {
        let preferred = menuPreferences.preferredTerminalBundleID
        if preferred != "auto",
           let match = Self.terminalDescriptors.first(where: { $0.bundleID == preferred }),
           NSWorkspace.shared.urlForApplication(withBundleIdentifier: match.bundleID) != nil {
            return match.name
        }
        for desc in Self.terminalDescriptors {
            if NSWorkspace.shared.urlForApplication(withBundleIdentifier: desc.bundleID) != nil {
                return desc.name
            }
        }
        return "终端"
    }

    private static let editorCandidates: [(bundleID: String, appPath: String, name: String, supportsDirectories: Bool)] = [
        ("com.google.antigravity", "/Applications/Antigravity.app", "Antigravity", true),
        ("com.todesktop.230313mzl4w4u92", "/Applications/Cursor.app", "Cursor", true),
        ("com.microsoft.VSCode", "/Applications/Visual Studio Code.app", "Visual Studio Code", true),
        ("com.exafunction.windsurf", "/Applications/Windsurf.app", "Windsurf", true),
        ("ai.opencode.desktop", "/Applications/OpenCode.app", "OpenCode", true),
        ("dev.zed.Zed", "/Applications/Zed.app", "Zed", true),
        ("com.sublimetext.4", "/Applications/Sublime Text.app", "Sublime Text", true),
        ("com.jetbrains.intellij", "/Applications/IntelliJ IDEA.app", "IntelliJ IDEA", true),
        ("com.jetbrains.pycharm", "/Applications/PyCharm.app", "PyCharm", true),
        ("com.jetbrains.WebStorm", "/Applications/WebStorm.app", "WebStorm", true),
        ("com.apple.dt.Xcode", "/Applications/Xcode.app", "Xcode", true),
        ("com.apple.TextEdit", "/System/Applications/TextEdit.app", "文本编辑", false)
    ]

    public func installedEditors() -> [FinderAppOption] {
        Self.editorCandidates.compactMap { cand in
            guard cand.supportsDirectories else { return nil }
            if NSWorkspace.shared.urlForApplication(withBundleIdentifier: cand.bundleID) != nil
                || FileManager.default.fileExists(atPath: cand.appPath) {
                return FinderAppOption(bundleID: cand.bundleID, name: cand.name)
            }
            return nil
        }
    }

    public func detectedEditorName() -> String {
        let preferred = menuPreferences.preferredEditorBundleID
        if preferred != "auto",
           let match = Self.editorCandidates.first(where: { $0.bundleID == preferred }),
           (NSWorkspace.shared.urlForApplication(withBundleIdentifier: match.bundleID) != nil
            || FileManager.default.fileExists(atPath: match.appPath)) {
            return match.name
        }
        for cand in Self.editorCandidates {
            if NSWorkspace.shared.urlForApplication(withBundleIdentifier: cand.bundleID) != nil
                || FileManager.default.fileExists(atPath: cand.appPath) {
                return cand.name
            }
        }
        return "文本编辑"
    }

    private func launchTerminal(_ desc: TerminalDescriptor, directory: String, appURL: URL) {
        let dirURL = URL(fileURLWithPath: directory)
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true

        switch desc.launch {
        case .openFolder:
            NSWorkspace.shared.open([dirURL], withApplicationAt: appURL, configuration: cfg)
        case .warpScheme:
            var comps = URLComponents(string: "warp://action/new_tab")
            comps?.queryItems = [URLQueryItem(name: "path", value: directory)]
            if let warpURL = comps?.url {
                NSWorkspace.shared.open(warpURL, configuration: cfg, completionHandler: nil)
            } else {
                NSWorkspace.shared.open([dirURL], withApplicationAt: appURL, configuration: cfg)
            }
        case .arguments(let makeArgs):
            cfg.createsNewApplicationInstance = true
            cfg.arguments = makeArgs(directory)
            NSWorkspace.shared.openApplication(at: appURL, configuration: cfg, completionHandler: nil)
        }
    }

    public func openInTerminal(directory: String) {
        let preferred = menuPreferences.preferredTerminalBundleID
        if preferred != "auto",
           let desc = Self.terminalDescriptors.first(where: { $0.bundleID == preferred }),
           let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: desc.bundleID) {
            launchTerminal(desc, directory: directory, appURL: appURL)
            return
        }

        for desc in Self.terminalDescriptors {
            if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: desc.bundleID) {
                launchTerminal(desc, directory: directory, appURL: appURL)
                return
            }
        }

        // Fallback via /usr/bin/open
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        proc.arguments = ["-a", "Terminal", "--", directory]
        try? proc.run()
    }

    public func openInEditor(path: String, preferredBundleID: String? = nil) {
        let targetURL = URL(fileURLWithPath: path)
        var isDirFlag: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: targetURL.path, isDirectory: &isDirFlag)
        let isPlainDirectory = exists
            && isDirFlag.boolValue
            && !NSWorkspace.shared.isFilePackage(atPath: targetURL.path)

        let requestedID = preferredBundleID ?? (menuPreferences.preferredEditorBundleID == "auto" ? nil : menuPreferences.preferredEditorBundleID)
        if let requestedID,
           !requestedID.isEmpty,
           let match = Self.editorCandidates.first(where: { $0.bundleID == requestedID }) {
            let canOpenDir = match.supportsDirectories
            if !isPlainDirectory || canOpenDir {
                if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: match.bundleID) {
                    let cfg = NSWorkspace.OpenConfiguration()
                    cfg.activates = true
                    NSWorkspace.shared.open([targetURL], withApplicationAt: appURL, configuration: cfg)
                    return
                }
                if FileManager.default.fileExists(atPath: match.appPath) {
                    let cfg = NSWorkspace.OpenConfiguration()
                    cfg.activates = true
                    NSWorkspace.shared.open([targetURL], withApplicationAt: URL(fileURLWithPath: match.appPath), configuration: cfg)
                    return
                }
            }
        }

        for cand in Self.editorCandidates {
            if isPlainDirectory && !cand.supportsDirectories {
                continue
            }
            if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: cand.bundleID) {
                let cfg = NSWorkspace.OpenConfiguration()
                cfg.activates = true
                NSWorkspace.shared.open([targetURL], withApplicationAt: appURL, configuration: cfg)
                return
            }
            if FileManager.default.fileExists(atPath: cand.appPath) {
                let cfg = NSWorkspace.OpenConfiguration()
                cfg.activates = true
                NSWorkspace.shared.open([targetURL], withApplicationAt: URL(fileURLWithPath: cand.appPath), configuration: cfg)
                return
            }
        }

        // Never open a folder with TextEdit.app; open in Finder cleanly instead
        if isPlainDirectory {
            NSWorkspace.shared.open(targetURL)
            postHUD(title: "未检测到代码编辑器，已在访达打开目录", subtitle: targetURL.lastPathComponent)
        } else {
            NSWorkspace.shared.open(targetURL)
        }
    }

    public func toggleHiddenFiles() {
        let domain = "com.apple.finder" as CFString
        let key = "AppleShowAllFiles" as CFString
        let currentRaw = CFPreferencesCopyAppValue(key, domain)
        let currentlyShowing: Bool
        if let boolVal = currentRaw as? Bool {
            currentlyShowing = boolVal
        } else if let strVal = currentRaw as? String {
            let low = strVal.lowercased()
            currentlyShowing = (low == "yes" || low == "true" || low == "1")
        } else if let numVal = currentRaw as? NSNumber {
            currentlyShowing = numVal.boolValue
        } else {
            currentlyShowing = false
        }

        let nextValue = !currentlyShowing
        CFPreferencesSetAppValue(key, nextValue ? kCFBooleanTrue : kCFBooleanFalse, domain)
        CFPreferencesAppSynchronize(domain)

        Task.detached(priority: .utility) {
            _ = Self.runProcess("/usr/bin/killall", args: ["Finder"])
        }
        postHUD(
            title: nextValue ? "已显示隐藏文件" : "已隐藏系统文件",
            subtitle: "访达正在刷新视图"
        )
    }

    // MARK: - Fallback Global Hotkey Quick Picker (Works in iCloud Drive too!)

    public func showQuickNewFilePicker() {
        let targetDir = queryFrontmostFinderDirectory() ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop").path
        pickerContextDirectory = targetDir
        refreshTemplates()

        let menu = NSMenu(title: "新建文件")
        let header = NSMenuItem(title: "目标目录：\(URL(fileURLWithPath: targetDir).lastPathComponent)", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        let builtInEntries: [(title: String, template: String)] = [
            ("Word 文档 (.docx)", "Document.docx"),
            ("Excel 表格 (.xlsx)", "Spreadsheet.xlsx"),
            ("PowerPoint 演示 (.pptx)", "Presentation.pptx"),
            ("文本文档 (.txt)", "Text.txt"),
            ("Markdown (.md)", "Note.md")
        ]
        for entry in builtInEntries {
            let item = NSMenuItem(title: entry.title, action: #selector(handlePickerSelection(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = entry.template
            menu.addItem(item)
        }

        let extras = templates.filter { !$0.isBuiltIn }
        if !extras.isEmpty {
            menu.addItem(.separator())
            for tpl in extras {
                let item = NSMenuItem(title: tpl.name, action: #selector(handlePickerSelection(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = tpl.name
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())
        let folderItem = NSMenuItem(title: "新建文件夹", action: #selector(handlePickerSelection(_:)), keyEquivalent: "")
        folderItem.target = self
        folderItem.representedObject = "folder"
        menu.addItem(folderItem)

        let mouseLoc = NSEvent.mouseLocation
        menu.popUp(positioning: nil, at: mouseLoc, in: nil)
    }

    @objc private func handlePickerSelection(_ sender: NSMenuItem) {
        guard let template = sender.representedObject as? String,
              let dir = pickerContextDirectory else { return }
        let defaultName: String? = (menuPreferences.useLocalizedDefaultFilename && template.lowercased() != "folder")
            ? "未命名"
            : nil
        do {
            let created = try createNewFile(in: dir, template: template, customFilename: defaultName, revealInFinder: false)
            postHUD(title: "已新建 \(created.lastPathComponent)", subtitle: dir)
        } catch {
            postHUD(title: "新建文件失败", subtitle: error.localizedDescription)
        }
    }

    private func queryFrontmostFinderDirectory() -> String? {
        let source = """
        tell application "Finder"
            if (count of Finder windows) > 0 then
                return POSIX path of (target of front Finder window as alias)
            else
                return POSIX path of (path to desktop as alias)
            end if
        end tell
        """
        var errorDict: NSDictionary?
        guard let script = NSAppleScript(source: source),
              let result = script.executeAndReturnError(&errorDict).stringValue else {
            return nil
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func postHUD(title: String, subtitle: String?) {
        var info: [String: Any] = ["title": title]
        if let subtitle { info["subtitle"] = subtitle }
        NotificationCenter.default.post(name: .kkShowHUD, object: nil, userInfo: info)
    }
}
