// G300sConfig.swift
// Native macOS utility (Swift + SwiftUI + IOKit HID) for configuring
// the onboard memory of a Logitech G300s mouse (VID 0x046D, PID 0xC246).
//
// Targets Apple Silicon macOS (compiled via build.sh with swiftc -parse-as-library -swift-version 5).
// Opens HID interface 1 strictly with kIOHIDOptionsTypeNone (never seizes the device).

import AppKit
import Foundation
import IOKit
import IOKit.hid
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Language

/// Returns the text for the chosen interface language (Arabic by default).
func L(_ ar: String, _ en: String) -> String {
    UserDefaults.standard.string(forKey: "language") == "en" ? en : ar
}

// MARK: - Protocol Constants

enum G300sConstants {
    static let vendorID: Int = 0x046D
    static let productID: Int = 0xC246
    static let profileReportIDs: [UInt8] = [0xF3, 0xF4, 0xF5]
    static let reportSize: Int = 35
    static let selectReportID: UInt8 = 0xF0

    static let pollingRates: [(hz: Int, byte: UInt8)] = [
        (125, 1),
        (250, 2),
        (500, 3),
        (1000, 0)
    ]

    static let dpiValues: [Int] = Array(stride(from: 250, through: 2500, by: 250))

    static var ledColors: [(value: UInt8, name: String, swatch: Color)] {
    [
        (0, L("مطفأة", "Off"), Color.gray.opacity(0.25)),
        (1, L("أحمر", "Red"), Color(red: 0.90, green: 0.18, blue: 0.22)),
        (2, L("أخضر", "Green"), Color(red: 0.14, green: 0.72, blue: 0.34)),
        (3, L("أصفر", "Yellow"), Color(red: 0.96, green: 0.78, blue: 0.12)),
        (4, L("أزرق", "Blue"), Color(red: 0.12, green: 0.45, blue: 0.94)),
        (5, L("بنفسجي", "Purple"), Color(red: 0.62, green: 0.26, blue: 0.90)),
        (6, L("سماوي", "Cyan"), Color(red: 0.08, green: 0.74, blue: 0.84)),
        (7, L("أبيض", "White"), Color(white: 0.96))
    ]
    }

    static var buttonNames: [String] {
    [
        L("كليك شمال", "Left click"),
        L("كليك يمين", "Right click"),
        L("كليك العجلة", "Wheel click"),
        "G4",
        "G5",
        "G6",
        "G7",
        "G8",
        "G9"
    ]
    }

    static var actions: [(code: UInt8, label: String)] {
    [
        (0x00, L("مفتاح كيبورد / بدون", "Keyboard key / none")),
        (0x01, L("كليك شمال", "Left click")),
        (0x02, L("كليك يمين", "Right click")),
        (0x03, L("كليك أوسط", "Middle click")),
        (0x04, L("زر ماوس 6", "Mouse button 6")),
        (0x05, L("زر ماوس 7", "Mouse button 7")),
        (0x06, L("زر ماوس 8", "Mouse button 8")),
        (0x07, L("زر ماوس 9", "Mouse button 9")),
        (0x08, L("زر ماوس 10", "Mouse button 10")),
        (0x09, L("زر ماوس 11", "Mouse button 11")),
        (0x0A, L("DPI أعلى", "DPI up")),
        (0x0B, L("DPI أقل", "DPI down")),
        (0x0C, L("تدوير DPI", "DPI cycle")),
        (0x0D, L("تبديل الوضع", "Mode switch")),
        (0x0E, "DPI Shift"),
        (0x0F, L("DPI الافتراضي", "Default DPI"))
    ]
    }

    static let modifiers: [(flag: UInt8, label: String)] = [
        (0x01, "⌃ Control"),
        (0x02, "⇧ Shift"),
        (0x04, "⌥ Option"),
        (0x08, "⌘ Command")
    ]

    static let keys: [(usage: UInt8, label: String)] = {
        var list: [(UInt8, String)] = [(0, "—")]
        let alphaNum = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ1234567890")
        for (idx, ch) in alphaNum.enumerated() {
            list.append((UInt8(4 + idx), String(ch)))
        }
        let punctuation1 = ["Return", "Escape", "Delete (Backspace)", "Tab", "Space", "-", "=", "[", "]", "\\"]
        for (idx, name) in punctuation1.enumerated() {
            list.append((UInt8(40 + idx), name))
        }
        let punctuation2 = [";", "'", "`", ",", ".", "/"]
        for (idx, name) in punctuation2.enumerated() {
            list.append((UInt8(51 + idx), name))
        }
        for i in 1...12 {
            list.append((UInt8(57 + i), "F\(i)"))
        }
        let nav: [(UInt8, String)] = [
            (74, "Home"),
            (75, "Page Up"),
            (76, "Forward Delete"),
            (77, "End"),
            (78, "Page Down"),
            (79, "→"),
            (80, "←"),
            (81, "↓"),
            (82, "↑")
        ]
        list.append(contentsOf: nav)
        return list
    }()

    static func knownHz(forByte byte: UInt8) -> Int? {
        pollingRates.first(where: { $0.byte == byte })?.hz
    }

    static func byte(forHz hz: Int) -> UInt8? {
        pollingRates.first(where: { $0.hz == hz })?.byte
    }

    static func selectProfileReport(slot: Int) -> [UInt8] {
        [selectReportID, 0x80 | (UInt8(slot & 0x03) << 4), 0x00, 0x00]
    }

    static func demoMemory() -> [UInt8: [UInt8]] {
        let baseHex = "03038404060a400100000200000300000400000500000001060001190d00000c0000"
        let baseBytes = Data(hexString: baseHex).map { Array($0) } ?? []
        var map: [UInt8: [UInt8]] = [:]
        for rid in profileReportIDs {
            map[rid] = [rid] + baseBytes
        }
        return map
    }
}

// MARK: - Hex & Error Helpers

extension Data {
    init?(hexString: String) {
        let cleaned = hexString.filter { !$0.isWhitespace }
        guard cleaned.count % 2 == 0 else { return nil }
        var bytes = [UInt8]()
        bytes.reserveCapacity(cleaned.count / 2)
        var index = cleaned.startIndex
        while index < cleaned.endIndex {
            let nextIndex = cleaned.index(index, offsetBy: 2)
            guard let byte = UInt8(cleaned[index..<nextIndex], radix: 16) else { return nil }
            bytes.append(byte)
            index = nextIndex
        }
        self.init(bytes)
    }

    var hexString: String {
        map { String(format: "%02x", $0) }.joined()
    }
}

struct ByteDiff: Identifiable, Sendable, Equatable {
    let index: Int
    let written: UInt8
    let read: UInt8

    var id: Int { index }

    var formatted: String {
        String(format: "[%d] %02x → %02x", index, written, read)
    }
}

enum G300sError: LocalizedError {
    case deviceNotFound
    case deviceDisconnected
    case permissionDenied(String)
    case openFailed(String)
    case unexpectedRead(expected: UInt8, actualLength: Int, actualID: UInt8?)
    case ioFailed(operation: String, code: IOReturn)
    case validation(String)
    case backupFailed(String)
    case restoreInvalid(String)
    case verifyMismatch(reportID: UInt8, diffs: [ByteDiff], written: [UInt8], read: [UInt8], backupPath: String)
    case restorePartialFailure(
        failedReportID: UInt8,
        underlying: Error,
        safetyBackupPath: String,
        syncedProfiles: [G300sProfile]?,
        verifySnapshot: VerificationSnapshot?
    )
    case restoreReactivateFailed(
        reportID: UInt8,
        underlying: Error,
        safetyBackupPath: String,
        restoredProfiles: [G300sProfile],
        restoredRaw: [UInt8: [UInt8]]
    )

    static func isPermissionError(_ code: IOReturn) -> Bool {
        code == kIOReturnNotPermitted || code == kIOReturnNotPrivileged
    }

    var errorDescription: String? {
        switch self {
        case .deviceNotFound:
            return L("لم يُعثر على الماوس Logitech G300s (046D:C246). تأكد من توصيله.", "Logitech G300s (046D:C246) not found. Make sure it is plugged in.")
        case .deviceDisconnected:
            return L("تم فصل الماوس أثناء العملية. أعد توصيله واضغط «إعادة الاتصال».", "The mouse was disconnected. Plug it back in and choose “Reconnect”.")
        case .permissionDenied(let detail):
            return L("تم رفض الوصول للماوس. فعّل صلاحية مراقبة الإدخال (Input Monitoring) لهذا التطبيق في إعدادات النظام ← الخصوصية والأمان ← مراقبة الإدخال. (\(detail))", "Access to the mouse was denied. Enable Input Monitoring for this app in System Settings → Privacy & Security → Input Monitoring. (\(detail))")
        case .openFailed(let detail):
            return L("تعذر فتح الماوس. فعّل Input Monitoring لتطبيق G300sConfig. (\(detail))", "Could not open the mouse. Enable Input Monitoring for G300sConfig. (\(detail))")
        case .unexpectedRead(let expected, let actualLength, let actualID):
            let idStr = actualID.map { String(format: "0x%02X", $0) } ?? "—"
            return L("قراءة غير متوقعة من الماوس (المتوقع 35 بايت بالمعرف \(String(format: "0x%02X", expected))، والمستلم \(actualLength) بايت بالمعرف \(idStr)).", "Unexpected read from the mouse (expected 35 bytes with ID \(String(format: "0x%02X", expected)), got \(actualLength) bytes with ID \(idStr)).")
        case .ioFailed(let op, let code):
            let hex = String(format: "0x%08X", UInt32(bitPattern: code))
            if Self.isPermissionError(code) {
                return L("تم رفض صلاحية \(op). فعّل مراقبة الإدخال (Input Monitoring) لتطبيق G300sConfig في إعدادات النظام ← الخصوصية والأمان ← مراقبة الإدخال. (\(hex))", "Permission denied: \(op). Enable Input Monitoring for G300sConfig in System Settings → Privacy & Security → Input Monitoring. (\(hex))")
            }
            if code == kIOReturnExclusiveAccess {
                return L("فشلت عملية \(op) لأن برنامجاً آخر يستحوذ على الماوس (مثل G HUB أو Karabiner). أغلقه وحاول مجدداً. (\(hex))", "Failed: \(op). Another app is holding the mouse (for example G HUB or Karabiner). Close it and try again. (\(hex))")
            }
            return L("فشلت عملية \(op) (رمز IOKit: \(hex)).", "Failed: \(op) (IOKit code \(hex)).")
        case .validation(let message), .backupFailed(let message), .restoreInvalid(let message):
            return message
        case .verifyMismatch(let rid, let diffs, _, _, let backupPath):
            let summary = diffs.map(\.formatted).joined(separator: L("، ", ", "))
            return L("كُتبت البيانات على الماوس لكن القراءة لا تطابق ما كُتب في الوضع \(String(format: "0x%02X", rid)). الاختلاف: \(summary). تم تحديث الواجهة بما قرئ فعلياً من الماوس. النسخة الاحتياطية: \(backupPath)", "Data was written, but the read-back does not match in mode \(String(format: "0x%02X", rid)). Difference: \(summary). The screen now shows what was read from the mouse. Backup: \(backupPath)")
        case .restorePartialFailure(let rid, let underlying, let safetyPath, let synced, _):
            let ridHex = String(format: "0x%02X", rid)
            let syncNote = synced != nil
                ? L("تمت إعادة قراءة الأوضاع الثلاثة لمزامنة الواجهة مع حالة الماوس الفعلية.", "All three modes were re-read to match the mouse.")
                : L("تعذرت إعادة قراءة حالة الماوس تلقائياً؛ اضغط «إعادة القراءة» للتحقق.", "Could not re-read the mouse automatically. Choose “Reload” to check.")
            return L("فشلت الاستعادة أثناء الوضع \(ridHex): \(underlying.localizedDescription) \(syncNote) نسخة الأمان: \(safetyPath)", "Restore failed at mode \(ridHex): \(underlying.localizedDescription) \(syncNote) Safety backup: \(safetyPath)")
        case .restoreReactivateFailed(let rid, let underlying, let safetyPath, _, _):
            let ridHex = String(format: "0x%02X", rid)
            return L("تمت استعادة الأوضاع الثلاثة والتحقق منها بنجاح، لكن تعذّرت إعادة تفعيل الوضع \(ridHex): \(underlying.localizedDescription) يمكنك تفعيله يدوياً من زر «تفعيل هذا الوضع». (نسخة الأمان السابقة: \(safetyPath))", "All three modes were restored and verified, but mode \(ridHex) could not be reactivated: \(underlying.localizedDescription) You can activate it with “Activate this mode”. (Previous safety backup: \(safetyPath))")
        }
    }
}

// MARK: - Profile Data Model

struct ButtonMapping: Equatable, Sendable {
    var action: UInt8
    var modifiers: UInt8
    var key: UInt8

    var isKeyboardOrNone: Bool {
        action == 0x00
    }

    var rightSideModifiers: UInt8 {
        modifiers & 0xF0
    }
}

struct G300sProfile: Equatable, Sendable {
    var reportID: UInt8
    var color: UInt8
    /// `nil` means preserve the original byte 2 (unknown polling rate) unchanged on encode.
    var pollingRate: Int?
    var dpi: [Int]
    var defaultDPIIndex: Int
    var dpiShift: Int
    var buttons: [ButtonMapping]
    var rawBytes: [UInt8]

    var hasLeftClick: Bool {
        buttons.contains { $0.action == 0x01 }
    }

    static func decode(from raw: [UInt8]) throws -> G300sProfile {
        guard raw.count == G300sConstants.reportSize else {
            throw G300sError.validation(L("طول التقرير يجب أن يكون 35 بايت.", "The report must be 35 bytes long."))
        }
        let color = raw[1] & 0x07
        let rate = G300sConstants.knownHz(forByte: raw[2])
        let dpi = (3...6).map { max(250, min(2500, Int(raw[$0] & 0x7F) * 250)) }
        var defaultIdx = 0
        for i in (0..<4).reversed() where (raw[3 + i] & 0x80) != 0 {
            defaultIdx = i
        }
        let shiftByte = raw[7]
        let shift = (1...10).contains(shiftByte) ? Int(shiftByte) * 250 : 0
        var buttons: [ButtonMapping] = []
        buttons.reserveCapacity(9)
        for i in 0..<9 {
            let offset = 8 + i * 3
            buttons.append(ButtonMapping(
                action: raw[offset],
                modifiers: raw[offset + 1],
                key: raw[offset + 2]
            ))
        }
        return G300sProfile(
            reportID: raw[0],
            color: color,
            pollingRate: rate,
            dpi: dpi,
            defaultDPIIndex: defaultIdx,
            dpiShift: shift,
            buttons: buttons,
            rawBytes: raw
        )
    }

    static func encode(_ profile: G300sProfile, previous old: [UInt8]) throws -> [UInt8] {
        guard old.count == G300sConstants.reportSize else {
            throw G300sError.validation(L("البيانات السابقة غير مكتملة (ليست 35 بايت).", "The previous data is incomplete (not 35 bytes)."))
        }
        guard (0...7).contains(profile.color) else {
            throw G300sError.validation(L("قيمة لون الإضاءة غير صحيحة.", "Invalid lighting colour."))
        }
        guard (0...3).contains(profile.defaultDPIIndex) else {
            throw G300sError.validation(L("فهرس DPI الافتراضي غير صحيح.", "Invalid default DPI index."))
        }
        guard profile.dpi.count == 4,
              profile.dpi.allSatisfy({ G300sConstants.dpiValues.contains($0) }) else {
            throw G300sError.validation(L("قيم DPI يجب أن تكون من 250 إلى 2500 بخطوة 250.", "DPI values must be 250 to 2500 in steps of 250."))
        }
        guard profile.buttons.count == 9 else {
            throw G300sError.validation(L("بيانات الأزرار غير مكتملة.", "Button data is incomplete."))
        }
        guard profile.buttons.contains(where: { $0.action == 0x01 }) else {
            throw G300sError.validation(L("يجب أن يظل زر واحد على الأقل مخصصاً لـ «كليك شمال».", "At least one button must stay assigned to “Left click”."))
        }

        var out = old
        // Keep bits 3-7 of byte 1 unchanged; set bits 0-2 to LED color.
        out[1] = (old[1] & 0xF8) | (profile.color & 0x07)

        // Preserve unknown byte 2 unchanged unless user explicitly chose a standard Hz rate.
        if let hz = profile.pollingRate {
            guard let rateByte = G300sConstants.byte(forHz: hz) else {
                throw G300sError.validation(L("معدل الاستجابة غير صحيح.", "Invalid polling rate."))
            }
            out[2] = rateByte
        } else {
            out[2] = old[2]
        }

        for i in 0..<4 {
            let level = UInt8(profile.dpi[i] / 250)
            out[3 + i] = level | (i == profile.defaultDPIIndex ? 0x80 : 0x00)
        }
        if G300sConstants.dpiValues.contains(profile.dpiShift) {
            out[7] = UInt8(profile.dpiShift / 250)
        } else if (1...10).contains(old[7]) {
            out[7] = 0x40
        }
        // Otherwise preserve old[7] unchanged.

        for i in 0..<9 {
            let offset = 8 + i * 3
            let b = profile.buttons[i]
            out[offset] = b.action
            // Preserve modifiers for all actions (mouse/DPI buttons support Ctrl/Shift/Option/Command).
            out[offset + 1] = b.modifiers
            // Clear key usage ID only when action is not keyboard/unassigned.
            out[offset + 2] = (b.action == 0x00) ? b.key : 0x00
        }
        return out
    }
}

// MARK: - HID Transport Layer

protocol G300sTransport: AnyObject, Sendable {
    var isDemo: Bool { get }
    var activeSlot: Int? { get }
    func getReport(reportID: UInt8) throws -> [UInt8]
    func putReport(_ data: [UInt8]) throws
    /// Report 0xF0: active profile (0...2) and active DPI level (0...3).
    func readState() throws -> (slot: Int, dpiIndex: Int)
}

/// Real hardware transport using IOKit HID.
/// Opens a fresh IOHIDDevice handle per operation with kIOHIDOptionsTypeNone
/// (never seizes the device), waits 0.6 s after writes and 0.3 s after closing.
final class IOKitG300sMouse: G300sTransport, @unchecked Sendable {
    let isDemo = false
    var activeSlot: Int? { nil }
    private let entryID: UInt64
    /// Cached F3 bytes read during probe so connectRealMouse avoids reading F3 twice.
    let initialReportF3: [UInt8]

    init() throws {
        let matching = IOServiceMatching(kIOHIDDeviceKey) as NSMutableDictionary
        matching[kIOHIDVendorIDKey] = G300sConstants.vendorID
        matching[kIOHIDProductIDKey] = G300sConstants.productID

        var iterator: io_iterator_t = IO_OBJECT_NULL
        let kr = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator)
        guard kr == KERN_SUCCESS else {
            throw G300sError.openFailed(String(format: "IOServiceGetMatchingServices: 0x%08X", UInt32(bitPattern: kr)))
        }
        defer { IOObjectRelease(iterator) }

        var candidates: [(entryID: UInt64, interfaceNumber: Int?)] = []
        while case let service = IOIteratorNext(iterator), service != IO_OBJECT_NULL {
            defer { IOObjectRelease(service) }
            var id: UInt64 = 0
            if IORegistryEntryGetRegistryEntryID(service, &id) == KERN_SUCCESS {
                let ifNum = Self.interfaceNumber(for: service)
                candidates.append((id, ifNum))
            }
        }

        guard !candidates.isEmpty else {
            throw G300sError.deviceNotFound
        }

        // Feature reports live on HID interface 1. Try interface 1 first.
        candidates.sort { lhs, rhs in
            (lhs.interfaceNumber == 1 ? 0 : 1) < (rhs.interfaceNumber == 1 ? 0 : 1)
        }

        var errors: [String] = []
        var sawPermissionDenied = false

        for candidate in candidates {
            let probe = IOKitG300sMouse(entryID: candidate.entryID, initialReportF3: [])
            do {
                let report = try probe.getReport(reportID: 0xF3)
                if report.count == G300sConstants.reportSize && report[0] == 0xF3 {
                    self.entryID = candidate.entryID
                    self.initialReportF3 = report
                    return
                }
                errors.append("short report (\(report.count) bytes)")
            } catch let error as G300sError {
                if case .ioFailed(_, let code) = error, G300sError.isPermissionError(code) {
                    sawPermissionDenied = true
                }
                errors.append(error.localizedDescription)
            } catch {
                errors.append(error.localizedDescription)
            }
        }

        let summary = errors.joined(separator: L("؛ ", "; "))
        if sawPermissionDenied {
            throw G300sError.permissionDenied(summary)
        }
        throw G300sError.openFailed(summary)
    }

    private init(entryID: UInt64, initialReportF3: [UInt8]) {
        self.entryID = entryID
        self.initialReportF3 = initialReportF3
    }

    private static func interfaceNumber(for service: io_service_t) -> Int? {
        let options = IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
        if let prop = IORegistryEntrySearchCFProperty(
            service,
            kIOServicePlane,
            "bInterfaceNumber" as CFString,
            kCFAllocatorDefault,
            options
        ) as? NSNumber {
            return prop.intValue
        }
        return nil
    }

    private func withFreshDevice<T>(waitAfterWrite: Bool = false, _ body: (IOHIDDevice) throws -> T) throws -> T {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(entryID))
        guard service != IO_OBJECT_NULL else {
            throw G300sError.deviceDisconnected
        }
        defer { IOObjectRelease(service) }

        guard let device = IOHIDDeviceCreate(kCFAllocatorDefault, service) else {
            throw G300sError.openFailed("IOHIDDeviceCreate returned nil.")
        }

        // CRITICAL: Always use kIOHIDOptionsTypeNone. Seizing freezes the mouse.
        let openStatus = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        guard openStatus == kIOReturnSuccess else {
            throw G300sError.ioFailed(operation: L("فتح الماوس", "open the mouse"), code: openStatus)
        }

        defer {
            IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
            Thread.sleep(forTimeInterval: 0.3)
        }

        let result = try body(device)
        if waitAfterWrite {
            Thread.sleep(forTimeInterval: 0.6)
        }
        return result
    }

    func readState() throws -> (slot: Int, dpiIndex: Int) {
        try withFreshDevice { device in
            var buffer = [UInt8](repeating: 0, count: 4)
            buffer[0] = G300sConstants.selectReportID
            var length: CFIndex = 4
            let status = buffer.withUnsafeMutableBufferPointer { ptr -> IOReturn in
                guard let base = ptr.baseAddress else { return kIOReturnBadArgument }
                return IOHIDDeviceGetReport(device, kIOHIDReportTypeFeature,
                                            CFIndex(G300sConstants.selectReportID), base, &length)
            }
            guard status == kIOReturnSuccess, length >= 2 else {
                throw G300sError.ioFailed(operation: L("قراءة الوضع النشط", "read the active mode"), code: status)
            }
            return (Int(buffer[1] >> 4), Int((buffer[1] >> 1) & 0x07))
        }
    }

    func getReport(reportID: UInt8) throws -> [UInt8] {
        let report = try withFreshDevice { device -> [UInt8] in
            var buffer = [UInt8](repeating: 0, count: G300sConstants.reportSize)
            buffer[0] = reportID
            var length: CFIndex = G300sConstants.reportSize
            let status = buffer.withUnsafeMutableBufferPointer { ptr -> IOReturn in
                guard let base = ptr.baseAddress else { return kIOReturnBadArgument }
                return IOHIDDeviceGetReport(
                    device,
                    kIOHIDReportTypeFeature,
                    CFIndex(reportID),
                    base,
                    &length
                )
            }
            guard status == kIOReturnSuccess else {
                throw G300sError.ioFailed(operation: L("قراءة التقرير \(String(format: "0x%02X", reportID))", "read report \(String(format: "0x%02X", reportID))"), code: status)
            }
            return Array(buffer.prefix(max(0, length)))
        }

        guard report.count == G300sConstants.reportSize, report.first == reportID else {
            throw G300sError.unexpectedRead(
                expected: reportID,
                actualLength: report.count,
                actualID: report.first
            )
        }
        return report
    }

    func putReport(_ data: [UInt8]) throws {
        guard let reportID = data.first else {
            throw G300sError.validation(L("التقرير فارغ.", "The report is empty."))
        }
        try withFreshDevice(waitAfterWrite: true) { device in
            let status = data.withUnsafeBufferPointer { ptr -> IOReturn in
                guard let base = ptr.baseAddress else { return kIOReturnBadArgument }
                return IOHIDDeviceSetReport(
                    device,
                    kIOHIDReportTypeFeature,
                    CFIndex(reportID),
                    base,
                    data.count
                )
            }
            guard status == kIOReturnSuccess else {
                throw G300sError.ioFailed(operation: L("كتابة التقرير \(String(format: "0x%02X", reportID))", "write report \(String(format: "0x%02X", reportID))"), code: status)
            }
        }
    }
}

/// In-memory simulation matching DemoMouse from the Python reference script,
/// with activeSlot tracking when receiving 0xF0 profile-selection reports.
final class DemoG300sMouse: G300sTransport, @unchecked Sendable {
    let isDemo = true
    private let lock = NSLock()
    private var memory: [UInt8: [UInt8]] = G300sConstants.demoMemory()
    private var _activeSlot: Int = 0

    var activeSlot: Int? {
        lock.lock()
        defer { lock.unlock() }
        return _activeSlot
    }

    func readState() throws -> (slot: Int, dpiIndex: Int) {
        lock.lock()
        defer { lock.unlock() }
        return (_activeSlot, 0)
    }

    func getReport(reportID: UInt8) throws -> [UInt8] {
        lock.lock()
        defer { lock.unlock() }
        guard let bytes = memory[reportID] else {
            throw G300sError.unexpectedRead(expected: reportID, actualLength: 0, actualID: nil)
        }
        return bytes
    }

    func putReport(_ data: [UInt8]) throws {
        lock.lock()
        defer { lock.unlock() }
        if data.count == 4 && data[0] == G300sConstants.selectReportID {
            guard data[1] & 0x80 != 0 else { return } // DPI-level command
            let slot = Int((data[1] >> 4) & 0x03)
            if (0...2).contains(slot) {
                _activeSlot = slot
            }
            return
        }
        if data.count == G300sConstants.reportSize, let rid = data.first {
            memory[rid] = data
        }
    }
}

// MARK: - Backup Storage

enum G300sBackupManager {
    static var backupDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("g300s_backups", isDirectory: true)
    }

    static func payload(from reports: [UInt8: [UInt8]]) -> [String: String] {
        var dict: [String: String] = [:]
        for rid in G300sConstants.profileReportIDs {
            if let bytes = reports[rid] {
                dict[String(format: "%02x", rid)] = Data(bytes).hexString
            }
        }
        return dict
    }

    static func saveBackup(from transport: G300sTransport, preRead: [UInt8: [UInt8]] = [:]) throws -> URL {
        var reports = preRead
        for rid in G300sConstants.profileReportIDs where reports[rid] == nil {
            reports[rid] = try transport.getReport(reportID: rid)
        }
        // Demo data goes to a temporary folder so it never pushes real backups out.
        let demoDir = FileManager.default.temporaryDirectory.appendingPathComponent("g300s_demo", isDirectory: true)
        if transport.isDemo { return try writeBackupJSON(payload(from: reports), into: demoDir) }
        return try saveBackupIfChanged(reports: reports).url
    }

    /// Writes an automatic backup only if the latest backup file does not already match `reports`.
    static func saveBackupIfChanged(reports: [UInt8: [UInt8]]) throws -> (url: URL, created: Bool) {
        let newPayload = payload(from: reports)
        if let url = automaticBackups(in: backupDirectory).first, readPayload(url) == newPayload {
            return (url, false)
        }
        let url = try writeBackupJSON(newPayload)
        return (url, true)
    }

    /// Timestamped backups, newest first. Files the user exported or renamed are not listed.
    static func automaticBackups(in dir: URL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return names
            .filter { $0.range(of: #"^g300s-\d{8}-\d{6}-\d{6}(-\d+)?\.json$"#, options: .regularExpression) != nil }
            .sorted(by: >)
            .map { dir.appendingPathComponent($0) }
    }

    private static func readPayload(_ url: URL) -> [String: String]? {
        guard let data = try? Data(contentsOf: url),
              let dict = try? JSONDecoder().decode([String: String].self, from: data) else {
            return nil
        }
        var lower: [String: String] = [:]
        for (k, v) in dict {
            lower[k.lowercased()] = v.lowercased()
        }
        return lower
    }

    static func encodeJSON(_ payload: [String: String]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(payload)
    }

    static func writeBackupJSON(_ payload: [String: String], into dir: URL = G300sBackupManager.backupDirectory) throws -> URL {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            throw G300sError.backupFailed(L("تعذر إنشاء مجلد النسخ الاحتياطية: \(error.localizedDescription)", "Could not create the backups folder: \(error.localizedDescription)"))
        }

        let now = Date()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let baseStamp = formatter.string(from: now)
        let microseconds = max(0, min(999_999, Calendar.current.component(.nanosecond, from: now) / 1000))
        let stem = String(format: "g300s-%@-%06d", baseStamp, microseconds)

        var candidate = dir.appendingPathComponent("\(stem).json")
        var counter = 1
        while fm.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(stem)-\(counter).json")
            counter += 1
        }

        do {
            let data = try encodeJSON(payload)
            try data.write(to: candidate, options: .atomic)
            if dir == backupDirectory { pruneBackups(keeping: 5, in: dir) }
            return candidate
        } catch {
            throw G300sError.backupFailed(L("تعذر حفظ النسخة الاحتياطية: \(error.localizedDescription)", "Could not save the backup: \(error.localizedDescription)"))
        }
    }

    /// Moves all but the newest automatic backups to the Trash, so nothing is lost for good.
    static func pruneBackups(keeping limit: Int, in dir: URL) {
        for url in automaticBackups(in: dir).dropFirst(limit) {
            try? FileManager.default.trashItem(at: url, resultingItemURL: nil)
        }
    }

    static func loadBackup(from url: URL) throws -> [(reportID: UInt8, bytes: [UInt8])] {
        let rawData: Data
        do {
            rawData = try Data(contentsOf: url)
        } catch {
            throw G300sError.restoreInvalid(L("تعذر قراءة ملف النسخة الاحتياطية: \(error.localizedDescription)", "Could not read the backup file: \(error.localizedDescription)"))
        }

        let decoded: [String: String]
        do {
            decoded = try JSONDecoder().decode([String: String].self, from: rawData)
        } catch {
            throw G300sError.restoreInvalid(L("ملف JSON غير صالح.", "Invalid JSON file."))
        }

        // Safely detect case-insensitive duplicate keys (e.g. "f3" and "F3") instead of crashing.
        var normalized: [String: String] = [:]
        for (rawKey, value) in decoded {
            let key = rawKey.lowercased()
            if normalized[key] != nil {
                throw G300sError.restoreInvalid(
                    L("ملف النسخة الاحتياطية يحتوي على مفتاح مكرر بعد توحيد حالة الأحرف: \(key.uppercased()).", "The backup file has a duplicate key: \(key.uppercased()).")
                )
            }
            normalized[key] = value
        }

        var reports: [(UInt8, [UInt8])] = []
        for rid in G300sConstants.profileReportIDs {
            let key = String(format: "%02x", rid)
            guard let hex = normalized[key], let data = Data(hexString: hex) else {
                throw G300sError.restoreInvalid(L("النسخة الاحتياطية تفتقد بيانات الوضع \(key.uppercased()).", "The backup is missing mode \(key.uppercased())."))
            }
            let bytes = Array(data)
            guard bytes.count == G300sConstants.reportSize, bytes[0] == rid else {
                throw G300sError.restoreInvalid(L("بيانات الوضع \(key.uppercased()) غير صالحة (يجب أن تكون 35 بايت).", "Data for mode \(key.uppercased()) is invalid (must be 35 bytes)."))
            }
            let profile = try G300sProfile.decode(from: bytes)
            guard profile.hasLeftClick else {
                throw G300sError.restoreInvalid(L("الوضع \(key.uppercased()) في النسخة الاحتياطية لا يحتوي على زر «كليك شمال». تم إلغاء الاستعادة للحماية.", "Mode \(key.uppercased()) in the backup has no “Left click” button. Restore cancelled for safety."))
            }
            reports.append((rid, bytes))
        }
        return reports
    }
}

// MARK: - Verification Details

struct VerificationSnapshot: Sendable, Equatable {
    let reportID: UInt8
    let written: [UInt8]
    let read: [UInt8]
    let diffs: [ByteDiff]
    let backupPath: String
}

enum G300sOperations {
    static func verify(
        transport: G300sTransport,
        reportID: UInt8,
        expected: [UInt8],
        backupPath: String,
        tries: Int = 8
    ) throws -> VerificationSnapshot {
        var lastRead: [UInt8] = []
        for attempt in 0..<tries {
            let got = try transport.getReport(reportID: reportID)
            lastRead = got
            if got == expected {
                return VerificationSnapshot(
                    reportID: reportID,
                    written: expected,
                    read: got,
                    diffs: [],
                    backupPath: backupPath
                )
            }
            if attempt < tries - 1 {
                Thread.sleep(forTimeInterval: 0.25)
            }
        }
        var diffs: [ByteDiff] = []
        for i in 0..<min(expected.count, lastRead.count) where expected[i] != lastRead[i] {
            diffs.append(ByteDiff(index: i, written: expected[i], read: lastRead[i]))
        }
        throw G300sError.verifyMismatch(
            reportID: reportID,
            diffs: diffs,
            written: expected,
            read: lastRead,
            backupPath: backupPath
        )
    }
}

// MARK: - Status Message

enum StatusKind {
    case info
    case success
    case warning
    case error
}

struct StatusMessage {
    let kind: StatusKind
    let text: String
}

// MARK: - ViewModel

@MainActor
final class G300sViewModel: ObservableObject {
    @Published var profiles: [G300sProfile] = []
    @Published var savedProfiles: [G300sProfile] = []
    @Published var savedRawReports: [UInt8: [UInt8]] = [:]
    @Published var selectedSlot: Int = 0
    @Published var activeHardwareSlot: Int? = nil
    @Published var isBusy: Bool = false
    @Published var busyLabel: String = ""
    @Published var isDemoMode: Bool = false
    @Published var isConnected: Bool = false
    @Published var status: StatusMessage?
    @Published var lastVerification: VerificationSnapshot?

    @Published var language: String = UserDefaults.standard.string(forKey: "language") ?? "ar" {
        didSet {
            UserDefaults.standard.set(language, forKey: "language")
            // Messages already on screen are in the old language.
            status = nil
        }
    }

    /// "night" or "day".
    @Published var theme: String = UserDefaults.standard.string(forKey: "theme") ?? "night" {
        didSet { UserDefaults.standard.set(theme, forKey: "theme") }
    }

    // Profile names live on the Mac: the mouse has no room for them.
    nonisolated static let defaultSlotNames = ["F3", "F4", "F5"]
    @Published var slotNames: [String] = {
        let saved = UserDefaults.standard.stringArray(forKey: "slotNames")
        return saved?.count == 3 ? saved! : G300sViewModel.defaultSlotNames
    }() {
        didSet { UserDefaults.standard.set(slotNames, forKey: "slotNames") }
    }

    // Timed lighting.
    @Published var cycleEnabled = false {
        didSet { if cycleEnabled != oldValue { cycleEnabled ? startCycle() : stopCycle() } }
    }
    @Published var cycleMinutes: Int = max(1, UserDefaults.standard.object(forKey: "cycleMinutes") as? Int ?? 5) {
        didSet {
            UserDefaults.standard.set(cycleMinutes, forKey: "cycleMinutes")
            if cycleEnabled { scheduleCycleTimer() }
        }
    }
    @Published var cycleColors: Set<UInt8> = {
        let saved = UserDefaults.standard.array(forKey: "cycleColors") as? [Int] ?? []
        return saved.isEmpty ? [1, 2, 4] : Set(saved.map { UInt8(clamping: $0) })
    }() {
        didSet { UserDefaults.standard.set(cycleColors.map { Int($0) }, forKey: "cycleColors") }
    }
    private var cycleTimer: Timer?
    private var cycleActivity: NSObjectProtocol?
    private var cycleLastColor: UInt8 = 0

    func name(for slot: Int) -> String {
        let custom = slotNames[slot].trimmingCharacters(in: .whitespaces)
        return custom.isEmpty ? Self.defaultSlotNames[slot] : custom
    }

    private var transport: G300sTransport?
    /// Dedicated serial queue so blocking HID calls and Thread.sleep
    /// never stall the main thread or Swift's cooperative thread pool.
    private let ioQueue = DispatchQueue(label: "local.g300s.hid", qos: .userInitiated)

    var activeProfile: G300sProfile? {
        guard profiles.indices.contains(selectedSlot) else { return nil }
        return profiles[selectedSlot]
    }

    var canSaveActiveProfile: Bool {
        guard !isBusy, let p = activeProfile else { return false }
        return p.hasLeftClick
    }

    func hasUnsavedChanges(slot: Int) -> Bool {
        guard profiles.indices.contains(slot), savedProfiles.indices.contains(slot) else {
            return false
        }
        return profiles[slot] != savedProfiles[slot]
    }

    var anyUnsavedChanges: Bool {
        (0..<min(profiles.count, savedProfiles.count)).contains { hasUnsavedChanges(slot: $0) }
    }

    private func runIO<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            ioQueue.async {
                do {
                    continuation.resume(returning: try work())
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Changes only the colour bits, keeping the active mode and DPI level.
    /// `slot == nil` means whichever mode is active. Must run on ioQueue.
    nonisolated private static func writeColor(_ color: UInt8, slot: Int?, transport: G300sTransport) throws -> Int {
        let state = try transport.readState()
        let target = slot ?? state.slot
        guard G300sConstants.profileReportIDs.indices.contains(target) else {
            throw G300sError.validation(L("الوضع النشط غير معروف.", "The active mode is unknown."))
        }
        var raw = try transport.getReport(reportID: G300sConstants.profileReportIDs[target])
        raw[1] = (raw[1] & 0xF8) | (color & 0x07)
        try transport.putReport(G300sConstants.selectProfileReport(slot: target))
        try transport.putReport(raw)
        // Re-select so the LED refreshes, then restore the DPI level.
        if G300sConstants.profileReportIDs.indices.contains(state.slot) {
            try transport.putReport(G300sConstants.selectProfileReport(slot: state.slot))
            try transport.putReport([G300sConstants.selectReportID, 0x40 | UInt8((state.dpiIndex & 0x03) << 1), 0, 0])
        }
        return target
    }

    private func startCycle() {
        cycleActivity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep, reason: L("تغيير إضاءة الماوس", "Changing mouse lighting"))
        cycleStep()
        scheduleCycleTimer()
    }

    private func scheduleCycleTimer() {
        cycleTimer?.invalidate()
        cycleTimer = Timer.scheduledTimer(withTimeInterval: Double(max(1, cycleMinutes)) * 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.cycleStep() }
        }
    }

    private func cycleStep() {
        guard cycleEnabled, let transport = self.transport else { return }
        let order = cycleColors.sorted()
        guard let color = order.first(where: { $0 > cycleLastColor }) ?? order.first else { return }
        cycleLastColor = color
        rememberColors()
        Task {
            do {
                let slot = try await runIO { try Self.writeColor(color, slot: nil, transport: transport) }
                self.activeHardwareSlot = slot
            } catch {
                self.status = StatusMessage(kind: .error, text: L("تعذر تغيير الإضاءة: \(error.localizedDescription)", "Could not change the lighting: \(error.localizedDescription)"))
            }
        }
    }

    /// Survives a crash or power cut, so the next connect can undo a temporary colour.
    nonisolated static let pendingColorsKey = "cycleOriginalColors"

    private func rememberColors() {
        guard !isDemoMode else { return }
        UserDefaults.standard.set(savedProfiles.map { Int($0.color) }, forKey: Self.pendingColorsKey)
    }

    private func stopCycle() {
        cycleTimer?.invalidate()
        cycleTimer = nil
        if let activity = cycleActivity { ProcessInfo.processInfo.endActivity(activity) }
        cycleActivity = nil
        restoreColors()
    }

    /// Puts back the saved colour of any mode that differs from it.
    /// Runs on the serial queue, so it follows any colour change already in progress.
    func restoreColors(waitUntilDone: Bool = false) {
        guard let transport = self.transport else { return }
        let saved = savedProfiles.map(\.color)
        let work: @Sendable () -> Void = {
            do {
                for (slot, color) in saved.enumerated() {
                    let raw = try transport.getReport(reportID: G300sConstants.profileReportIDs[slot])
                    if raw[1] & 0x07 != color {
                        _ = try Self.writeColor(color, slot: slot, transport: transport)
                    }
                }
                if !transport.isDemo { UserDefaults.standard.removeObject(forKey: Self.pendingColorsKey) }
            } catch {
                // Keep the remembered colours: the next connect retries.
            }
        }
        if waitUntilDone { ioQueue.sync(execute: work) } else { ioQueue.async(execute: work) }
    }

    func undoCurrentSlot() {
        guard profiles.indices.contains(selectedSlot),
              savedProfiles.indices.contains(selectedSlot) else { return }
        profiles[selectedSlot] = savedProfiles[selectedSlot]
        lastVerification = nil
        status = StatusMessage(kind: .info, text: L("تم التراجع عن التعديلات غير المحفوظة في الوضع \(name(for: selectedSlot)).", "Unsaved changes in mode \(name(for: selectedSlot)) were undone."))
    }

    func connectRealMouse() {
        guard !isBusy else { return }
        cycleEnabled = false
        isBusy = true
        busyLabel = L("جارٍ الاتصال بالماوس...", "Connecting to the mouse...")
        status = nil
        lastVerification = nil

        Task {
            do {
                let result: (IOKitG300sMouse, [G300sProfile], [UInt8: [UInt8]], URL?, Bool) = try await runIO {
                    let mouse = try IOKitG300sMouse()
                    // Reuse F3 already fetched during interface probe (only 3 reads total).
                    var rawMap: [UInt8: [UInt8]] = [0xF3: mouse.initialReportF3]
                    if let colors = UserDefaults.standard.array(forKey: Self.pendingColorsKey) as? [Int], colors.count == 3 {
                        for (slot, color) in colors.enumerated() {
                            _ = try Self.writeColor(UInt8(clamping: color), slot: slot, transport: mouse)
                        }
                        UserDefaults.standard.removeObject(forKey: Self.pendingColorsKey)
                        rawMap = [:] // the cached F3 is stale now
                    }
                    var loaded: [G300sProfile] = []
                    for rid in G300sConstants.profileReportIDs {
                        let raw: [UInt8]
                        if let cached = rawMap[rid] {
                            raw = cached
                        } else {
                            raw = try mouse.getReport(reportID: rid)
                            rawMap[rid] = raw
                        }
                        loaded.append(try G300sProfile.decode(from: raw))
                    }
                    let backupResult = try G300sBackupManager.saveBackupIfChanged(reports: rawMap)
                    return (mouse, loaded, rawMap, backupResult.url, backupResult.created)
                }
                self.transport = result.0
                self.profiles = result.1
                self.savedProfiles = result.1
                self.savedRawReports = result.2
                self.isConnected = true
                self.isDemoMode = false
                self.activeHardwareSlot = nil
                let backupNote: String
                if result.4, let url = result.3 {
                    backupNote = L("حُفظت نسخة احتياطية جديدة: \(url.path)", "New backup saved: \(url.path)")
                } else {
                    backupNote = L("محتوى الماوس مطابق لآخر نسخة احتياطية موجودة (لم يُنشأ ملف مكرر).", "The mouse matches the latest backup (no duplicate file created).")
                }
                self.status = StatusMessage(
                    kind: .success,
                    text: L("تم الاتصال بالماوس G300s وقراءة الأوضاع الثلاثة. \(backupNote)", "Connected to the G300s and read all three modes. \(backupNote)")
                )
            } catch {
                self.isConnected = false
                self.transport = nil
                self.status = StatusMessage(kind: .error, text: error.localizedDescription)
            }
            self.isBusy = false
            self.busyLabel = ""
        }
    }

    func startDemoMode() {
        guard !isBusy else { return }
        let demo = DemoG300sMouse()
        isBusy = true
        busyLabel = L("تشغيل وضع المحاكاة...", "Starting demo mode...")
        lastVerification = nil

        Task {
            do {
                let result: ([G300sProfile], [UInt8: [UInt8]], Int?) = try await runIO {
                    var rawMap: [UInt8: [UInt8]] = [:]
                    var list: [G300sProfile] = []
                    for rid in G300sConstants.profileReportIDs {
                        let raw = try demo.getReport(reportID: rid)
                        rawMap[rid] = raw
                        list.append(try G300sProfile.decode(from: raw))
                    }
                    return (list, rawMap, demo.activeSlot)
                }
                self.transport = demo
                self.profiles = result.0
                self.savedProfiles = result.0
                self.savedRawReports = result.1
                self.activeHardwareSlot = result.2
                self.isConnected = true
                self.isDemoMode = true
                self.status = StatusMessage(
                    kind: .info,
                    text: L("وضع المحاكاة نشط (بيانات تجريبية مطابقة للسكربت — لن يُكتب شيء على الماوس).", "Demo mode is on (sample data, nothing is written to the mouse).")
                )
            } catch {
                self.status = StatusMessage(kind: .error, text: error.localizedDescription)
            }
            self.isBusy = false
            self.busyLabel = ""
        }
    }

    func saveCurrentProfile() {
        guard !isBusy, let transport = self.transport, profiles.indices.contains(selectedSlot) else { return }
        let slot = selectedSlot
        var edited = profiles[slot]
        edited.dpi = Array(repeating: edited.dpi[edited.defaultDPIIndex], count: 4)
        edited.dpiShift = 0

        guard edited.hasLeftClick else {
            status = StatusMessage(
                kind: .error,
                text: L("لا يمكن الحفظ: يجب أن يظل زر واحد على الأقل مخصصاً لـ «كليك شمال».", "Cannot save: at least one button must stay assigned to “Left click”.")
            )
            return
        }

        let toWrite = edited
        isBusy = true
        busyLabel = L("جارٍ الحفظ والتحقق...", "Saving and verifying...")
        lastVerification = nil

        Task {
            do {
                let outcome: (G300sProfile, [UInt8], VerificationSnapshot, URL, Int?) = try await runIO {
                    let rid = G300sConstants.profileReportIDs[slot]
                    let oldRaw = try transport.getReport(reportID: rid)
                    let newRaw = try G300sProfile.encode(toWrite, previous: oldRaw)

                    // Mandatory backup of all 3 profiles before every write (reusing oldRaw for current slot).
                    let backupURL = try G300sBackupManager.saveBackup(from: transport, preRead: [rid: oldRaw])

                    // Select the target profile first, matching the Python reference.
                    try transport.putReport(G300sConstants.selectProfileReport(slot: slot))
                    try transport.putReport(newRaw)

                    let verification = try G300sOperations.verify(
                        transport: transport,
                        reportID: rid,
                        expected: newRaw,
                        backupPath: backupURL.path
                    )
                    let decoded = try G300sProfile.decode(from: newRaw)
                    return (decoded, newRaw, verification, backupURL, transport.activeSlot)
                }

                self.profiles[slot] = outcome.0
                if self.savedProfiles.indices.contains(slot) {
                    self.savedProfiles[slot] = outcome.0
                }
                if self.cycleEnabled { self.rememberColors() }
                self.savedRawReports[outcome.0.reportID] = outcome.1
                self.lastVerification = outcome.2
                self.activeHardwareSlot = outcome.4 ?? slot
                self.status = StatusMessage(
                    kind: .success,
                    text: L("تم الحفظ والتحقق من تطابق جميع البايتات الـ 35. النسخة الاحتياطية: \(outcome.3.path)", "Saved and verified (all 35 bytes match). Backup: \(outcome.3.path)")
                )
            } catch let error as G300sError {
                if case .verifyMismatch(let rid, let diffs, let written, let read, let backupPath) = error {
                    self.lastVerification = VerificationSnapshot(
                        reportID: rid,
                        written: written,
                        read: read,
                        diffs: diffs,
                        backupPath: backupPath
                    )
                    self.activeHardwareSlot = transport.activeSlot ?? slot
                    // Sync UI with the actual bytes read back from the mouse.
                    if read.count == G300sConstants.reportSize,
                       let actualProfile = try? G300sProfile.decode(from: read) {
                        self.profiles[slot] = actualProfile
                        if self.savedProfiles.indices.contains(slot) {
                            self.savedProfiles[slot] = actualProfile
                        }
                        self.savedRawReports[rid] = read
                    }
                }
                self.status = StatusMessage(kind: .error, text: error.localizedDescription)
            } catch {
                self.status = StatusMessage(kind: .error, text: error.localizedDescription)
            }
            self.isBusy = false
            self.busyLabel = ""
        }
    }

    func activateCurrentProfile() {
        guard !isBusy, let transport = self.transport else { return }
        let slot = selectedSlot
        isBusy = true
        busyLabel = L("جارٍ تفعيل الوضع...", "Activating mode...")

        Task {
            do {
                let reportedSlot: Int? = try await runIO {
                    try transport.putReport(G300sConstants.selectProfileReport(slot: slot))
                    return transport.activeSlot
                }
                self.activeHardwareSlot = reportedSlot ?? slot
                self.status = StatusMessage(kind: .success, text: L("تم تفعيل الوضع \(self.name(for: slot)).", "Mode \(self.name(for: slot)) activated."))
            } catch {
                self.status = StatusMessage(kind: .error, text: error.localizedDescription)
            }
            self.isBusy = false
            self.busyLabel = ""
        }
    }

    func reloadFromMouse() {
        guard !isBusy, let transport = self.transport else { return }
        cycleEnabled = false
        isBusy = true
        busyLabel = L("جارٍ إعادة القراءة...", "Reloading...")
        lastVerification = nil

        Task {
            do {
                let result: ([G300sProfile], [UInt8: [UInt8]], Int?) = try await runIO {
                    var rawMap: [UInt8: [UInt8]] = [:]
                    var list: [G300sProfile] = []
                    for rid in G300sConstants.profileReportIDs {
                        let raw = try transport.getReport(reportID: rid)
                        rawMap[rid] = raw
                        list.append(try G300sProfile.decode(from: raw))
                    }
                    return (list, rawMap, transport.activeSlot)
                }
                self.profiles = result.0
                self.savedProfiles = result.0
                self.savedRawReports = result.1
                if let active = result.2 {
                    self.activeHardwareSlot = active
                }
                self.status = StatusMessage(kind: .info, text: L("تمت إعادة قراءة الأوضاع الثلاثة من الماوس.", "All three modes were re-read from the mouse."))
            } catch {
                self.status = StatusMessage(kind: .error, text: error.localizedDescription)
            }
            self.isBusy = false
            self.busyLabel = ""
        }
    }

    func exportProfilesJSON() {
        guard !savedRawReports.isEmpty else { return }
        let panel = NSSavePanel()
        panel.title = L("تصدير الأوضاع الثلاثة (JSON)", "Export all three modes (JSON)")
        panel.allowedContentTypes = [.json]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        panel.nameFieldStringValue = "g300s-export-\(formatter.string(from: Date())).json"

        let dir = G300sBackupManager.backupDirectory
        if FileManager.default.fileExists(atPath: dir.path) {
            panel.directoryURL = dir
        }

        guard panel.runModal() == .OK, let destination = panel.url else { return }

        do {
            let data = try G300sBackupManager.encodeJSON(G300sBackupManager.payload(from: savedRawReports))
            try data.write(to: destination, options: .atomic)
            status = StatusMessage(kind: .success, text: L("تم تصدير الأوضاع الثلاثة (آخر حالة محفوظة) إلى: \(destination.path)", "All three modes (last saved state) exported to: \(destination.path)"))
        } catch {
            status = StatusMessage(kind: .error, text: L("تعذر تصدير الملف: \(error.localizedDescription)", "Could not export the file: \(error.localizedDescription)"))
        }
    }

    func chooseAndRestoreBackup() {
        guard !isBusy, let transport = self.transport else { return }

        let panel = NSOpenPanel()
        panel.title = L("استعادة نسخة احتياطية", "Restore backup")
        panel.message = L("اختر ملف JSON للنسخة الاحتياطية (F3 / F4 / F5)", "Choose a JSON backup file (F3 / F4 / F5)")
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false

        let dir = G300sBackupManager.backupDirectory
        if FileManager.default.fileExists(atPath: dir.path) {
            panel.directoryURL = dir
        }

        guard panel.runModal() == .OK, let selectedURL = panel.url else { return }

        cycleEnabled = false
        let targetSlotToReactivate = selectedSlot
        isBusy = true
        busyLabel = L("جارٍ استعادة النسخة الاحتياطية...", "Restoring backup...")
        lastVerification = nil

        Task {
            do {
                let result: ([G300sProfile], [UInt8: [UInt8]], URL, Int?) = try await runIO {
                    let backupReports = try G300sBackupManager.loadBackup(from: selectedURL)
                    // Mandatory safety backup before overwriting all 3 profiles.
                    let safetyBackup = try G300sBackupManager.saveBackup(from: transport)

                    var restoredProfiles: [G300sProfile] = []
                    var restoredRaw: [UInt8: [UInt8]] = [:]

                    for (slot, item) in backupReports.enumerated() {
                        do {
                            try transport.putReport(G300sConstants.selectProfileReport(slot: slot))
                            try transport.putReport(item.bytes)
                            _ = try G300sOperations.verify(
                                transport: transport,
                                reportID: item.reportID,
                                expected: item.bytes,
                                backupPath: safetyBackup.path
                            )
                            restoredRaw[item.reportID] = item.bytes
                            restoredProfiles.append(try G300sProfile.decode(from: item.bytes))
                        } catch let stepError {
                            // Best-effort re-read all 3 profiles so the UI reflects actual mouse state.
                            var synced: [G300sProfile]? = nil
                            var syncedList: [G300sProfile] = []
                            var ok = true
                            for rid in G300sConstants.profileReportIDs {
                                if let actualRaw = try? transport.getReport(reportID: rid),
                                   let actualProfile = try? G300sProfile.decode(from: actualRaw) {
                                    syncedList.append(actualProfile)
                                } else {
                                    ok = false
                                    break
                                }
                            }
                            if ok && syncedList.count == 3 {
                                synced = syncedList
                            }

                            var snap: VerificationSnapshot? = nil
                            if case G300sError.verifyMismatch(let rid, let diffs, let written, let read, let path) = stepError {
                                snap = VerificationSnapshot(
                                    reportID: rid,
                                    written: written,
                                    read: read,
                                    diffs: diffs,
                                    backupPath: path
                                )
                            }

                            throw G300sError.restorePartialFailure(
                                failedReportID: item.reportID,
                                underlying: stepError,
                                safetyBackupPath: safetyBackup.path,
                                syncedProfiles: synced,
                                verifySnapshot: snap
                            )
                        }
                    }

                    // Re-activate the slot the user was working on instead of leaving the mouse on F5.
                    do {
                        try transport.putReport(G300sConstants.selectProfileReport(slot: targetSlotToReactivate))
                    } catch let reactivateError {
                        throw G300sError.restoreReactivateFailed(
                            reportID: G300sConstants.profileReportIDs[targetSlotToReactivate],
                            underlying: reactivateError,
                            safetyBackupPath: safetyBackup.path,
                            restoredProfiles: restoredProfiles,
                            restoredRaw: restoredRaw
                        )
                    }
                    return (restoredProfiles, restoredRaw, safetyBackup, transport.activeSlot)
                }

                self.profiles = result.0
                self.savedProfiles = result.0
                self.savedRawReports = result.1
                self.activeHardwareSlot = result.3 ?? targetSlotToReactivate
                let activeHex = String(format: "%02X", G300sConstants.profileReportIDs[targetSlotToReactivate])
                self.status = StatusMessage(
                    kind: .success,
                    text: L("تمت استعادة النسخة الاحتياطية والتحقق من الأوضاع الثلاثة، وأُعيد تفعيل الوضع \(activeHex). (نسخة الأمان السابقة: \(result.2.path))", "Backup restored and all three modes verified. Mode \(activeHex) reactivated. (Previous safety backup: \(result.2.path))")
                )
            } catch let error as G300sError {
                switch error {
                case .restorePartialFailure(_, _, _, let synced, let snap):
                    if let snap = snap {
                        self.lastVerification = snap
                    }
                    if let synced = synced {
                        self.profiles = synced
                        self.savedProfiles = synced
                        var rawMap: [UInt8: [UInt8]] = [:]
                        for p in synced {
                            rawMap[p.reportID] = p.rawBytes
                        }
                        self.savedRawReports = rawMap
                    }
                    self.status = StatusMessage(kind: .error, text: error.localizedDescription)
                case .restoreReactivateFailed(_, _, _, let restoredProfiles, let restoredRaw):
                    self.profiles = restoredProfiles
                    self.savedProfiles = restoredProfiles
                    self.savedRawReports = restoredRaw
                    self.status = StatusMessage(kind: .warning, text: error.localizedDescription)
                default:
                    self.status = StatusMessage(kind: .error, text: error.localizedDescription)
                }
            } catch {
                self.status = StatusMessage(kind: .error, text: error.localizedDescription)
            }
            self.isBusy = false
            self.busyLabel = ""
        }
    }

    func openBackupsFolder() {
        let dir = G300sBackupManager.backupDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    func openInputMonitoringSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - Window Close Guard

final class WindowCloseDelegate: NSObject, NSWindowDelegate {
    weak var viewModel: G300sViewModel?

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard let vm = viewModel else { return true }
        let hasUnsaved = MainActor.assumeIsolated { vm.anyUnsavedChanges }
        guard hasUnsaved else { return true }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("توجد تعديلات غير محفوظة", "You have unsaved changes")
        alert.informativeText = L("لديك تعديلات لم تُحفظ على الماوس بعد. هل تريد إغلاق التطبيق وتجاهلها؟", "Some changes are not saved to the mouse yet. Close the app and discard them?")
        alert.addButton(withTitle: L("إلغاء", "Cancel"))
        alert.addButton(withTitle: L("تجاهل وإغلاق", "Discard and close"))
        let response = alert.runModal()
        return response == .alertSecondButtonReturn
    }
}

struct WindowAccessor: NSViewRepresentable {
    let viewModel: G300sViewModel
    let delegate: WindowCloseDelegate

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window {
                delegate.viewModel = viewModel
                window.delegate = delegate
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        delegate.viewModel = viewModel
        if let window = nsView.window, window.delegate !== delegate {
            window.delegate = delegate
        }
    }
}

// MARK: - SwiftUI Views

@MainActor
final class ViewFlags: ObservableObject {
    @Published var selectedButton = 0
    @Published var confirmReload = false
    @Published var confirmReconnect = false
    @Published var confirmRestore = false
    @Published var renaming = false
}

/// Colours that follow the night / day setting.
enum Theme {
    private static func dyn(_ day: UInt32, _ night: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? night : day
            return NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }
    static let bg = dyn(0xECEBF0, 0x0B0A14)
    static let card = dyn(0xFFFFFF, 0x12101C)
    static let fill = dyn(0xF1F0F5, 0x1D1B28)
    static let line = dyn(0xDFDDE6, 0x292735)
    static let muted = dyn(0x605C70, 0xA7A3BB)
    static let accent = dyn(0x6C46D6, 0x8B62F0)
    static let accentText = dyn(0x5A35C4, 0xB79CFF)
    static let amber = dyn(0x9A6200, 0xE8A93C)
}

struct CardStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 20).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Theme.line, lineWidth: 1))
    }
}

/// Rounded button: filled violet when `prominent`, outlined violet when `selected`.
struct PillStyle: ButtonStyle {
    var selected = false
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        PillBody(configuration: configuration, selected: selected, prominent: prominent)
    }

    private struct PillBody: View {
        let configuration: ButtonStyleConfiguration
        let selected: Bool
        let prominent: Bool
        @Environment(\.isEnabled) var isEnabled

        var body: some View {
            configuration.label
                .font(.system(size: 13, weight: selected || prominent ? .semibold : .regular))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .foregroundStyle(prominent ? Color.white : (selected ? Theme.accentText : Color.primary))
                .background(RoundedRectangle(cornerRadius: 12).fill(prominent ? Theme.accent : (selected ? Theme.accent.opacity(0.18) : Theme.fill)))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(selected ? Theme.accent : Theme.line, lineWidth: 1))
                .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
                .contentShape(Rectangle())
        }
    }
}

struct Segments<Value: Hashable>: View {
    let items: [(value: Value, label: String)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.value) { item in
                let on = item.value == selection
                Button {
                    selection = item.value
                } label: {
                    Text(item.label)
                        .font(.system(size: 13, weight: on ? .semibold : .regular))
                        .foregroundStyle(on ? Color.white : Theme.muted)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity)
                        .background(RoundedRectangle(cornerRadius: 9).fill(on ? Theme.accent : Color.clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.fill))
    }
}

struct SectionHeader: View {
    let icon: String
    let title: String
    let subtitle: String
    var tint: Color = Theme.accentText

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 17))
                .foregroundStyle(tint)
                .frame(width: 40, height: 40)
                .background(Circle().fill(tint.opacity(0.14)))
                .overlay(Circle().strokeBorder(tint.opacity(0.7), lineWidth: 1))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 16, weight: .semibold))
                Text(subtitle).font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
        }
    }
}

struct ContentView: View {
    @ObservedObject var vm: G300sViewModel
    let closeDelegate: WindowCloseDelegate

    // @StateObject instead of @State: the SwiftUI macro plugin is not available
    // when building with the Command Line Tools only.
    @StateObject private var ui = ViewFlags()

    private var ready: Bool {
        vm.isConnected && vm.profiles.indices.contains(vm.selectedSlot)
    }

    var body: some View {
        VStack(spacing: 12) {
            headerBar
            if ready { modeBar }
            ScrollView {
                VStack(spacing: 12) {
                    if let status = vm.status {
                        StatusBanner(status: status)
                    }
                    if let verification = vm.lastVerification, !verification.diffs.isEmpty {
                        DiffInspectorView(snapshot: verification)
                    }
                    if ready {
                        columns(profile: $vm.profiles[vm.selectedSlot])
                    } else {
                        disconnectedView
                    }
                }
            }
            if ready { saveBar }
        }
        .padding(16)
        .id(vm.language)
        .frame(minWidth: 1000, minHeight: 680)
        .background(Theme.bg)
        .tint(Theme.accent)
        .background(WindowAccessor(viewModel: vm, delegate: closeDelegate))
        .onAppear {
            if !vm.isConnected && !vm.isBusy {
                vm.connectRealMouse()
            }
        }
        .confirmationDialog(
            L("توجد تعديلات غير محفوظة", "You have unsaved changes"),
            isPresented: $ui.confirmReload,
            titleVisibility: .visible
        ) {
            Button(L("تجاهل التعديلات وإعادة القراءة", "Discard changes and reload"), role: .destructive) {
                vm.reloadFromMouse()
            }
            Button(L("إلغاء", "Cancel"), role: .cancel) {}
        } message: {
            Text(L("إعادة القراءة من الماوس ستلغي التعديلات غير المحفوظة في الواجهة.", "Reloading from the mouse will discard your unsaved changes."))
        }
        .confirmationDialog(
            L("توجد تعديلات غير محفوظة", "You have unsaved changes"),
            isPresented: $ui.confirmReconnect,
            titleVisibility: .visible
        ) {
            Button(L("تجاهل التعديلات وإعادة الاتصال", "Discard changes and reconnect"), role: .destructive) {
                vm.connectRealMouse()
            }
            Button(L("إلغاء", "Cancel"), role: .cancel) {}
        } message: {
            Text(L("إعادة الاتصال ستعيد قراءة الأوضاع الثلاثة وتلغي التعديلات غير المحفوظة.", "Reconnecting re-reads all three modes and discards unsaved changes."))
        }
        .confirmationDialog(
            L("توجد تعديلات غير محفوظة", "You have unsaved changes"),
            isPresented: $ui.confirmRestore,
            titleVisibility: .visible
        ) {
            Button(L("تجاهل التعديلات ومتابعة الاستعادة", "Discard changes and restore"), role: .destructive) {
                vm.chooseAndRestoreBackup()
            }
            Button(L("إلغاء", "Cancel"), role: .cancel) {}
        } message: {
            Text(L("استعادة نسخة احتياطية ستستبدل الأوضاع الثلاثة وتلغي التعديلات غير المحفوظة في الواجهة.", "Restoring a backup replaces all three modes and discards unsaved changes."))
        }
    }

    // MARK: Header

    private var connectionText: String {
        if vm.isDemoMode {
            return L("وضع المحاكاة — لن يُكتب شيء على الماوس", "Demo mode: nothing is written to the mouse")
        }
        guard vm.isConnected else { return L("غير متصل", "Not connected") }
        if let s = vm.activeHardwareSlot, G300sConstants.profileReportIDs.indices.contains(s) {
            return L("● متصل · الوضع المُفعّل: \(vm.name(for: s))", "● Connected · Active mode: \(vm.name(for: s))")
        }
        return L("● متصل", "● Connected")
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("G300s").font(.system(size: 19, weight: .bold))
                Text(connectionText).font(.system(size: 12)).foregroundStyle(Theme.accentText)
            }
            Spacer()
            if vm.isBusy {
                ProgressView().controlSize(.small)
                Text(vm.busyLabel).font(.caption).foregroundStyle(Theme.muted)
            }
            Segments(items: [(value: "ar", label: "العربية"), (value: "en", label: "English")], selection: $vm.language)
                .frame(width: 170)
            Button {
                vm.theme = vm.theme == "night" ? "day" : "night"
            } label: {
                Image(systemName: vm.theme == "night" ? "sun.max" : "moon")
            }
            .buttonStyle(PillStyle())
            .help(vm.theme == "night" ? L("الوضع النهاري", "Day mode") : L("الوضع الليلي", "Night mode"))
            settingsMenu
        }
    }

    private var settingsMenu: some View {
        Menu {
            Button(L("إعادة القراءة من الماوس", "Reload from mouse")) {
                if vm.anyUnsavedChanges { ui.confirmReload = true } else { vm.reloadFromMouse() }
            }
            .disabled(!vm.isConnected)
            Button(vm.isDemoMode ? L("الاتصال بالماوس", "Connect to mouse") : L("إعادة الاتصال", "Reconnect")) {
                if vm.anyUnsavedChanges { ui.confirmReconnect = true } else { vm.connectRealMouse() }
            }
            Divider()
            Button(L("مجلد النسخ الاحتياطية", "Backups folder")) { vm.openBackupsFolder() }
            Button(L("تصدير JSON", "Export JSON")) { vm.exportProfilesJSON() }
                .disabled(!vm.isConnected)
            Button(L("استعادة نسخة احتياطية", "Restore backup")) {
                if vm.anyUnsavedChanges { ui.confirmRestore = true } else { vm.chooseAndRestoreBackup() }
            }
            .disabled(!vm.isConnected)
        } label: {
            Label(L("الإعدادات", "Settings"), systemImage: "gearshape")
        }
        .fixedSize()
        .disabled(vm.isBusy)
    }

    // MARK: Modes

    private var modeBar: some View {
        HStack(spacing: 8) {
            ForEach(0..<3, id: \.self) { slot in
                modePill(slot)
            }
            Button {
                ui.renaming = true
            } label: {
                Image(systemName: "pencil")
            }
            .buttonStyle(PillStyle())
            .help(L("تغيير اسم الوضع", "Rename mode"))
            .popover(isPresented: $ui.renaming) { renamePopover }
            Spacer()
            Button {
                vm.activateCurrentProfile()
            } label: {
                Label(L("تفعيل هذا الوضع", "Activate this mode"), systemImage: "bolt")
            }
            .buttonStyle(PillStyle())
            .disabled(vm.isBusy)
        }
    }

    private func modePill(_ slot: Int) -> some View {
        let icons = ["globe", "gamecontroller", "square.stack.3d.up"]
        let title = vm.name(for: slot) + (vm.hasUnsavedChanges(slot: slot) ? " •" : "")
        return Button {
            vm.selectedSlot = slot
        } label: {
            Label(title, systemImage: icons[slot])
        }
        .buttonStyle(PillStyle(selected: vm.selectedSlot == slot))
        .disabled(vm.isBusy)
    }

    private var renamePopover: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("اسم الوضع", "Mode name")).font(.headline)
            TextField(G300sViewModel.defaultSlotNames[vm.selectedSlot], text: Binding(
                get: { vm.slotNames[vm.selectedSlot] },
                set: { vm.slotNames[vm.selectedSlot] = String($0.prefix(12)) }
            ))
            .textFieldStyle(.roundedBorder)
            .frame(width: 200)
            .onSubmit { ui.renaming = false }
            Text(L("مثل: جيمينج، تصفح", "e.g. Gaming, Browsing"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(14)
    }

    // MARK: Columns

    private func columns(profile: Binding<G300sProfile>) -> some View {
        HStack(alignment: .top, spacing: 12) {
            buttonsCard(profile: profile)
                .frame(width: 440)
            VStack(spacing: 12) {
                lightingCard(profile: profile)
                dpiCard(profile: profile)
                pollingCard(profile: profile)
            }
        }
    }

    private func buttonsCard(profile: Binding<G300sProfile>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(icon: "computermouse", title: L("الأزرار", "Buttons"),
                          subtitle: L("اضغط على زر في الماوس لتعديله", "Click a button on the mouse to edit it"))

            MouseDiagramView(
                selected: ui.selectedButton,
                ledColor: ledSwatch(profile.wrappedValue.color),
                onSelect: { ui.selectedButton = $0 }
            )
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 16).fill(Color(red: 0.082, green: 0.09, blue: 0.11)))

            if !profile.wrappedValue.hasLeftClick {
                Label(L("يجب تخصيص زر واحد على الأقل لـ «كليك شمال» قبل الحفظ", "Assign at least one button to “Left click” before saving"), systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red)
            }

            ButtonRowView(
                buttonName: G300sConstants.buttonNames[ui.selectedButton],
                button: Binding(
                    get: { profile.wrappedValue.buttons[ui.selectedButton] },
                    set: { profile.wrappedValue.buttons[ui.selectedButton] = $0 }
                )
            )
            .id("\(vm.selectedSlot)-\(ui.selectedButton)")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(CardStyle())
    }

    // MARK: Lighting

    private func ledSwatch(_ value: UInt8) -> Color {
        G300sConstants.ledColors.first(where: { $0.value == value })?.swatch ?? Color.gray
    }

    private func lightingSummary(_ color: UInt8) -> String {
        if vm.cycleEnabled {
            return L("تتغير كل \(vm.cycleMinutes) دقيقة", "Changes every \(vm.cycleMinutes) min")
        }
        let name = G300sConstants.ledColors.first(where: { $0.value == color })?.name ?? "—"
        return L("\(name)، لون ثابت", "\(name), solid")
    }

    private func lightingCard(profile: Binding<G300sProfile>) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                SectionHeader(icon: "lightbulb", title: L("الإضاءة", "Lighting"),
                              subtitle: lightingSummary(profile.wrappedValue.color), tint: Theme.amber)
                Spacer()
                Segments(items: [(value: false, label: L("لون ثابت", "Solid")),
                                 (value: true, label: L("ألوان متغيرة", "Changing"))],
                         selection: $vm.cycleEnabled)
                    .frame(width: 210)
            }

            HStack(spacing: 0) {
                ForEach(G300sConstants.ledColors, id: \.value) { item in
                    colorDot(item.value, name: item.name, swatch: item.swatch, profile: profile)
                        .frame(maxWidth: .infinity)
                }
            }

            if vm.cycleEnabled {
                cycleControls
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(CardStyle())
    }

    private func colorDot(_ value: UInt8, name: String, swatch: Color, profile: Binding<G300sProfile>) -> some View {
        let on = vm.cycleEnabled ? vm.cycleColors.contains(value) : profile.wrappedValue.color == value
        return Button {
            if !vm.cycleEnabled {
                profile.wrappedValue.color = value
            } else if !on {
                vm.cycleColors.insert(value)
            } else if vm.cycleColors.count > 1 {
                vm.cycleColors.remove(value)
            }
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    Circle().fill(swatch).frame(width: 34, height: 34)
                    if on {
                        Image(systemName: "checkmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(value == 0 ? Color.primary : Color.black)
                    }
                }
                .padding(3)
                .overlay(Circle().strokeBorder(on ? Theme.amber : Theme.line, lineWidth: on ? 2 : 1))
                Text(name).font(.system(size: 11)).foregroundStyle(Theme.muted)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var cycleControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            Stepper(value: $vm.cycleMinutes, in: 1...240) {
                HStack(spacing: 4) {
                    Text(L("تغيير اللون كل", "Change colour every"))
                    TextField("", value: Binding(
                        get: { vm.cycleMinutes },
                        set: { vm.cycleMinutes = min(240, max(1, $0)) }
                    ), format: .number)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 55)
                    Text(L("دقيقة", "min"))
                }
            }
            Text(L("يعمل فوراً طالما التطبيق مفتوح. اختر «لون ثابت» لإيقافه.", "Runs immediately while the app is open. Choose “Solid” to stop."))
                .font(.caption)
                .foregroundStyle(Theme.muted)
        }
    }

    // MARK: Performance

    private func dpiCard(profile: Binding<G300sProfile>) -> some View {
        let current = profile.wrappedValue.dpi[profile.wrappedValue.defaultDPIIndex]
        let value = Binding<Double>(
            get: { Double(current) },
            set: { new in
                let dpi = Int((new / 250).rounded()) * 250
                guard dpi != current else { return }
                profile.wrappedValue.dpi = [dpi, dpi, dpi, dpi]
                profile.wrappedValue.dpiShift = 0
            }
        )
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionHeader(icon: "speedometer", title: L("سرعة المؤشر", "Pointer speed"), subtitle: "DPI")
                Spacer()
                Text(String(current))
                    .font(.system(size: 28, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Theme.accentText)
            }
            Slider(value: value, in: 250...2500, step: 250)
                .environment(\.layoutDirection, .leftToRight)
                .accessibilityLabel("DPI")
            HStack {
                Text("250")
                Spacer()
                Text("2500")
            }
            .font(.caption)
            .foregroundStyle(Theme.muted)
            .environment(\.layoutDirection, .leftToRight)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(CardStyle())
    }

    private func pollingCard(profile: Binding<G300sProfile>) -> some View {
        let rates: [(value: Int?, label: String)] = [125, 250, 500, 1000].map { (value: Optional($0), label: "\($0) Hz") }
        return VStack(alignment: .leading, spacing: 12) {
            SectionHeader(icon: "waveform.path.ecg", title: L("سرعة الاستجابة", "Polling rate"),
                          subtitle: L("عدد مرات إرسال الماوس لحركته في الثانية", "How many times per second the mouse reports movement"))
            Segments(items: rates, selection: profile.pollingRate)
                .environment(\.layoutDirection, .leftToRight)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(CardStyle())
    }

    // MARK: Save bar

    private var saveBar: some View {
        let unsaved = vm.hasUnsavedChanges(slot: vm.selectedSlot)
        return HStack(spacing: 10) {
            Label(unsaved ? L("تعديلات غير محفوظة", "Unsaved changes") : L("كل التعديلات محفوظة", "All changes saved"),
                  systemImage: unsaved ? "exclamationmark.circle" : "checkmark.circle")
                .foregroundStyle(unsaved ? Theme.amber : Theme.muted)
            Spacer()
            Button {
                vm.undoCurrentSlot()
            } label: {
                Label(L("تراجع", "Undo"), systemImage: "arrow.uturn.backward")
            }
            .buttonStyle(PillStyle())
            .disabled(vm.isBusy || !unsaved)
            Button {
                vm.saveCurrentProfile()
            } label: {
                Label(L("حفظ على الماوس", "Save to mouse"), systemImage: "square.and.arrow.down")
            }
            .buttonStyle(PillStyle(prominent: true))
            .disabled(!vm.canSaveActiveProfile)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 18).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.line, lineWidth: 1))
    }

    private var disconnectedView: some View {
        VStack(spacing: 14) {
            Image(systemName: "computermouse")
                .font(.system(size: 42))
                .foregroundStyle(Theme.muted)

            Text(L("الماوس غير متصل حالياً", "Mouse not connected"))
                .font(.title3.weight(.semibold))

            Text(L("تأكد من توصيل ماوس Logitech G300s ومنح التطبيق صلاحية مراقبة الإدخال (Input Monitoring) من إعدادات النظام.", "Make sure the Logitech G300s is plugged in and the app has Input Monitoring permission in System Settings."))
                .font(.subheadline)
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)

            HStack(spacing: 12) {
                Button(L("إعادة الاتصال بالماوس", "Reconnect to mouse")) { vm.connectRealMouse() }
                    .buttonStyle(PillStyle(prominent: true))
                    .disabled(vm.isBusy)
                Button(L("فتح إعدادات مراقبة الإدخال", "Open Input Monitoring settings")) { vm.openInputMonitoringSettings() }
                    .buttonStyle(PillStyle())
                Button(L("وضع المحاكاة (بدون ماوس)", "Demo mode (no mouse)")) { vm.startDemoMode() }
                    .buttonStyle(PillStyle())
                    .disabled(vm.isBusy)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .modifier(CardStyle())
    }
}

struct FixedShape: Shape {
    let shape: Path
    func path(in rect: CGRect) -> Path { shape }
}

/// Outlines of the mouse drawing, in its own 752 x 1210 coordinate space.
enum MouseArt {
    static let scale: CGFloat = 335.0 / 1210.0

    private static func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: (x - 160) * scale, y: (y - 60) * scale)
    }

    static func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { pt(x, y) }

    static func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, radius: CGFloat) -> Path {
        let o = pt(x, y)
        return Path(roundedRect: CGRect(x: o.x, y: o.y, width: w * scale, height: h * scale), cornerRadius: radius * scale)
    }

    static func side(_ x: CGFloat) -> CGFloat { 1072 - x }

    static func mainButton(mirrored: Bool) -> Path {
        let m: (CGFloat) -> CGFloat = { mirrored ? side($0) : $0 }
        var p = Path()
        p.move(to: pt(m(522), 193))
        p.addCurve(to: pt(m(274), 470), control1: pt(m(370), 200), control2: pt(m(276), 322))
        p.addLine(to: pt(m(271), 581))
        p.addLine(to: pt(m(485), 581))
        p.addLine(to: pt(m(485), 398))
        p.addLine(to: pt(m(522), 398))
        p.closeSubpath()
        return p
    }

    static func upperSide(mirrored: Bool) -> Path {
        let m: (CGFloat) -> CGFloat = { mirrored ? side($0) : $0 }
        var p = Path()
        p.move(to: pt(m(254), 262))
        p.addLine(to: pt(m(276), 290))
        p.addLine(to: pt(m(267), 455))
        p.addLine(to: pt(m(220), 455))
        p.addCurve(to: pt(m(254), 262), control1: pt(m(226), 370), control2: pt(m(236), 310))
        p.closeSubpath()
        return p
    }

    static func lowerSide(mirrored: Bool) -> Path {
        let m: (CGFloat) -> CGFloat = { mirrored ? side($0) : $0 }
        var p = Path()
        p.move(to: pt(m(220), 466))
        p.addLine(to: pt(m(267), 466))
        p.addLine(to: pt(m(267), 606))
        p.addLine(to: pt(m(220), 597))
        p.closeSubpath()
        return p
    }

    static var body: Path {
        var p = Path()
        p.move(to: pt(536, 172))
        p.addCurve(to: pt(253, 355), control1: pt(384, 172), control2: pt(292, 262))
        p.addCurve(to: pt(199, 862), control1: pt(222, 470), control2: pt(202, 700))
        p.addCurve(to: pt(536, 1244), control1: pt(202, 1080), control2: pt(345, 1244))
        p.addCurve(to: pt(873, 862), control1: pt(727, 1244), control2: pt(870, 1080))
        p.addCurve(to: pt(819, 355), control1: pt(870, 700), control2: pt(850, 470))
        p.addCurve(to: pt(536, 172), control1: pt(780, 262), control2: pt(688, 172))
        p.closeSubpath()
        return p
    }

    static func led(mirrored: Bool) -> Path {
        let m: (CGFloat) -> CGFloat = { mirrored ? side($0) : $0 }
        var p = Path()
        p.move(to: pt(m(239), 602))
        p.addCurve(to: pt(m(239), 990), control1: pt(m(216), 700), control2: pt(m(216), 890))
        return p
    }
}

/// Top view of the G300s. Button indices follow the profile order:
/// 0 left, 1 right, 2 wheel, 3...8 = G4...G9. G9 sits above G8.
struct MouseDiagramView: View {
    let selected: Int
    let ledColor: Color
    let onSelect: (Int) -> Void

    let outline = Color(red: 0.19, green: 0.23, blue: 0.29)

    var body: some View {
        ZStack {
            FixedShape(shape: MouseArt.box(525, 80, 22, 95, radius: 0)).fill(outline)
            FixedShape(shape: MouseArt.body).fill(Color(red: 0.09, green: 0.10, blue: 0.125))
            FixedShape(shape: MouseArt.body).stroke(outline, lineWidth: 2)

            part(0, MouseArt.mainButton(mirrored: false), "L", at: MouseArt.point(391, 480))
            part(1, MouseArt.mainButton(mirrored: true), "R", at: MouseArt.point(679, 468))
            part(4, MouseArt.upperSide(mirrored: false), "G5", at: MouseArt.point(246, 390))
            part(6, MouseArt.upperSide(mirrored: true), "G7", at: MouseArt.point(826, 390))
            part(3, MouseArt.lowerSide(mirrored: false), "G4", at: MouseArt.point(243, 536))
            part(5, MouseArt.lowerSide(mirrored: true), "G6", at: MouseArt.point(829, 536))
            part(2, MouseArt.box(498, 277, 76, 168, radius: 34), "⋮", at: MouseArt.point(536, 361))
            part(8, MouseArt.box(492, 490, 90, 76, radius: 20), "G9", at: MouseArt.point(537, 528))
            part(7, MouseArt.box(489, 590, 94, 76, radius: 20), "G8", at: MouseArt.point(536, 628))

            ledStrip(MouseArt.led(mirrored: false))
            ledStrip(MouseArt.led(mirrored: true))

            Text("G300s")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(Color(white: 0.5))
                .position(MouseArt.point(536, 1075))
        }
        .frame(width: 752 * MouseArt.scale, height: 335)
        .environment(\.layoutDirection, .leftToRight)
    }

    private func ledStrip(_ path: Path) -> some View {
        ZStack {
            FixedShape(shape: path).stroke(ledColor.opacity(0.2), style: StrokeStyle(lineWidth: 12, lineCap: .round))
            FixedShape(shape: path).stroke(ledColor, style: StrokeStyle(lineWidth: 5, lineCap: .round))
        }
        .allowsHitTesting(false)
    }

    private func part(_ index: Int, _ path: Path, _ label: String, at position: CGPoint) -> some View {
        let on = selected == index
        return Button {
            onSelect(index)
        } label: {
            ZStack {
                FixedShape(shape: path).fill(on ? Theme.accent : Color(red: 0.115, green: 0.13, blue: 0.165))
                FixedShape(shape: path).stroke(on ? Color(red: 0.77, green: 0.68, blue: 1) : outline, lineWidth: 1.5)
                Text(label)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color.white)
                    .position(position)
            }
            .contentShape(FixedShape(shape: path))
        }
        .buttonStyle(.plain)
        .help(G300sConstants.buttonNames[index])
        .accessibilityLabel(G300sConstants.buttonNames[index])
    }
}

struct ButtonRowView: View {
    let buttonName: String
    @Binding var button: ButtonMapping

    private var actionOptions: [(code: UInt8, label: String)] {
        if G300sConstants.actions.contains(where: { $0.code == button.action }) {
            return G300sConstants.actions
        }
        return G300sConstants.actions + [(button.action, String(format: L("قيمة 0x%02X", "Value 0x%02X"), button.action))]
    }

    private var keyOptions: [(usage: UInt8, label: String)] {
        if G300sConstants.keys.contains(where: { $0.usage == button.key }) {
            return G300sConstants.keys
        }
        return G300sConstants.keys + [(button.key, String(format: L("قيمة 0x%02X", "Value 0x%02X"), button.key))]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            row(L("الزر", "Button")) {
                Text(buttonName).font(.system(size: 13, weight: .bold))
            }
            row(L("الوظيفة", "Action")) { actionPicker }
            row(L("المفتاح", "Key")) { keyPicker }
            row(L("مع", "With")) { modifierKeys }
            notes
        }
    }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 10) {
            Text(title).foregroundStyle(Theme.muted).frame(width: 70, alignment: .leading)
            content()
            Spacer(minLength: 0)
        }
    }

    private var actionPicker: some View {
        Picker(L("الإجراء", "Action"), selection: Binding(
            get: { button.action },
            set: { newAction in
                button.action = newAction
                if newAction != 0x00 {
                    // Clear only key usage ID; preserve modifiers because G300s supports them on mouse/DPI buttons.
                    button.key = 0
                }
            }
        )) {
            ForEach(actionOptions, id: \.code) { item in
                Text(item.label).tag(item.code)
            }
        }
        .labelsHidden()
        .frame(maxWidth: 240)
    }

    private var keyPicker: some View {
        Picker(L("المفتاح", "Key"), selection: $button.key) {
            ForEach(keyOptions, id: \.usage) { item in
                Text(item.label).tag(item.usage)
            }
        }
        .labelsHidden()
        .frame(maxWidth: 240)
        .disabled(!button.isKeyboardOrNone)
        .environment(\.layoutDirection, .leftToRight)
    }

    private var modifierKeys: some View {
        HStack(spacing: 5) {
            ForEach(G300sConstants.modifiers, id: \.flag) { mod in
                let on = (button.modifiers & mod.flag) != 0
                Button {
                    button.modifiers ^= mod.flag
                } label: {
                    Text(mod.label)
                        .font(.system(size: 12))
                        .fixedSize()
                        .padding(.horizontal, 7)
                        .padding(.vertical, 5)
                        .foregroundStyle(on ? Color.white : Color.primary)
                        .background(RoundedRectangle(cornerRadius: 9).fill(on ? Theme.accent : Theme.fill))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .environment(\.layoutDirection, .leftToRight)
    }

    @ViewBuilder
    private var notes: some View {
        if button.action != 0x00 && button.modifiers != 0 {
            Text(L("ملاحظة: توجد معدّلات (modifiers) مرتبطة بإجراء ماوس/DPI وسيتم الاحتفاظ بها.", "Note: modifiers are attached to this mouse/DPI action and will be kept."))
                .font(.caption2)
                .foregroundStyle(Theme.amber)
        }
        if button.rightSideModifiers != 0 {
            HStack(spacing: 6) {
                Text(String(format: L("معدّلات يمنى محفوظة: 0x%02X", "Right-side modifiers kept: 0x%02X"), button.rightSideModifiers))
                    .font(.caption2)
                    .foregroundStyle(Theme.muted)
                Button(L("مسح اليمنى", "Clear right side")) {
                    button.modifiers &= 0x0F
                }
                .font(.caption2)
                .buttonStyle(.link)
            }
        }
    }
}

struct StatusBanner: View {
    let status: StatusMessage

    private var tint: Color {
        switch status.kind {
        case .info: return .blue
        case .success: return .green
        case .warning: return .orange
        case .error: return .red
        }
    }

    private var symbol: String {
        switch status.kind {
        case .info: return "info.circle.fill"
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
            Text(status.text)
                .font(.subheadline)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(tint.opacity(0.09))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(tint.opacity(0.35), lineWidth: 1)
        )
    }
}

struct DiffInspectorView: View {
    let snapshot: VerificationSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("تفاصيل اختلاف القراءة عن المكتوب (الوضع \(String(format: "0x%02X", snapshot.reportID)))", "Read-back differences (mode \(String(format: "0x%02X", snapshot.reportID)))"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.red)

            Text(snapshot.diffs.map(\.formatted).joined(separator: "   |   "))
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .environment(\.layoutDirection, .leftToRight)

            Divider()

            VStack(alignment: .leading, spacing: 4) {
                Text(L("المكتوب:", "Written:"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Text(snapshot.written.map { String(format: "%02x", $0) }.joined(separator: " "))
                    .font(.system(.caption2, design: .monospaced))
                    .textSelection(.enabled)
                    .environment(\.layoutDirection, .leftToRight)

                Text(L("المقروء:", "Read:"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
                Text(snapshot.read.map { String(format: "%02x", $0) }.joined(separator: " "))
                    .font(.system(.caption2, design: .monospaced))
                    .textSelection(.enabled)
                    .environment(\.layoutDirection, .leftToRight)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.red.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Color.red.opacity(0.3), lineWidth: 1)
        )
    }
}

// MARK: - Self Test

/// `precondition` stays active in optimised builds, unlike `assert`.
enum SelfTest {
    static func run() {
        do {
            for (rid, raw) in G300sConstants.demoMemory() {
                var profile = try G300sProfile.decode(from: raw)
                let same = try G300sProfile.encode(profile, previous: raw)
                precondition(same == raw, "round trip changed report \(rid)")
                profile.color = 5
                let changed = try G300sProfile.encode(profile, previous: raw)
                precondition(changed.indices.filter { changed[$0] != raw[$0] } == [1], "colour must change byte 1 only")
            }
            let fm = FileManager.default
            let dir = fm.temporaryDirectory.appendingPathComponent("g300s_selftest_\(UUID().uuidString)", isDirectory: true)
            defer { try? fm.removeItem(at: dir) }
            for _ in 0..<3 { _ = try G300sBackupManager.writeBackupJSON(["f3": "00"], into: dir) }
            _ = try G300sBackupManager.encodeJSON([:]).write(to: dir.appendingPathComponent("g300s-export.json"))
            G300sBackupManager.pruneBackups(keeping: 2, in: dir)
            precondition(G300sBackupManager.automaticBackups(in: dir).count == 2, "prune kept the wrong number")
            precondition(fm.fileExists(atPath: dir.appendingPathComponent("g300s-export.json").path), "prune touched an export")
            print("Self-test passed.")
        } catch {
            preconditionFailure("Self-test failed: \(error)")
        }
    }
}

// MARK: - App Entry Point

final class AppDelegate: NSObject, NSApplicationDelegate {
    let closeDelegate = WindowCloseDelegate()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApp.activate()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let vm = closeDelegate.viewModel else { return .terminateNow }
        // Avoid double-prompting when quitting via closing the last window (windowShouldClose already confirmed).
        let hasVisibleWindow = sender.windows.contains { $0.isVisible }
        guard hasVisibleWindow else { return .terminateNow }

        let hasUnsaved = MainActor.assumeIsolated { vm.anyUnsavedChanges }
        guard hasUnsaved else { return .terminateNow }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("توجد تعديلات غير محفوظة", "You have unsaved changes")
        alert.informativeText = L("لديك تعديلات لم تُحفظ على الماوس بعد. هل تريد إنهاء التطبيق وتجاهلها؟", "Some changes are not saved to the mouse yet. Quit the app and discard them?")
        alert.addButton(withTitle: L("إلغاء", "Cancel"))
        alert.addButton(withTitle: L("تجاهل وإنهاء", "Discard and quit"))
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Keep running in the Dock while timed lighting is on.
        MainActor.assumeIsolated { !(closeDelegate.viewModel?.cycleEnabled ?? false) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            if let vm = closeDelegate.viewModel, vm.cycleEnabled {
                vm.restoreColors(waitUntilDone: true)
            }
        }
    }
}

@main
struct G300sConfigApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var viewModel = G300sViewModel()

    init() {
        if CommandLine.arguments.contains("--selftest") {
            SelfTest.run()
            exit(0)
        }
    }

    var body: some Scene {
        Window("G300s Config", id: "main") {
            ContentView(vm: viewModel, closeDelegate: appDelegate.closeDelegate)
                .environment(\.layoutDirection, viewModel.language == "en" ? .leftToRight : .rightToLeft)
                .environment(\.locale, Locale(identifier: viewModel.language == "en" ? "en_US" : "ar_EG"))
                .preferredColorScheme(viewModel.theme == "day" ? .light : .dark)
        }
        .defaultSize(width: 1080, height: 820)
    }
}
