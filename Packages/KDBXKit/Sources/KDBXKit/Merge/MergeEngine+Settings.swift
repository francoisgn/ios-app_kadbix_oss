// SPDX-License-Identifier: MPL-2.0
import Foundation

/// One setting that the two versions do not have alike.
struct SettingChoice: Sendable {
    let setting: MergeSetting
    let side: MergeSide
    let isConflict: Bool
    /// Both sides' own change times.
    let times: (mine: KDBXTimestamp?, theirs: KDBXTimestamp?)

    var id: MergeConflictID { .init(subject: .setting(setting), aspect: .content) }
    var question: MergeConflict? { isConflict ? MergeConflict(id: id, kind: .edited, suggested: side) : nil }

    /// The time of the side taken; later than the other side's, for the apps that only look at the time.
    func time(taking side: MergeSide, now: KDBXTimestamp) -> KDBXTimestamp? {
        let (taken, other) = side == .mine ? (times.mine, times.theirs) : (times.theirs, times.mine)
        guard other != nil, MergeTime(taken) <= MergeTime(other) else { return taken }
        return MergeTime(other).next(now: now)
    }
}

// XSD `Meta`: name, description, default user name, recycle bin and templates group have their own change time;
// `SettingsChanged` is the "last date/time when a database setting (stored in the Meta element) has been changed", and dates
// the others. Which elements it covers is not said, and KeePass 2.62 does not take them all: KDBX-NOTES G38.
extension MergeEngine {
    /// The settings that differ, in a fixed order, the custom data and the icons last.
    static func settings(mine: Database, theirs: Database, base: Database?) -> [SettingChoice] {
        var choices: [SettingChoice] = []
        /// Two bins are one bin (`fold`): nothing to ask, but a vault that has one keeps one.
        func oneBin(_ choice: Choice) -> Choice {
            guard (mine.meta.recycleBinEnabled ?? true) == (theirs.meta.recycleBinEnabled ?? true) else { return choice }
            let bins = (mine: mine.binUUID(TreeIndex(mine.root)), theirs: theirs.binUUID(TreeIndex(theirs.root)))
            guard (bins.mine == nil) != (bins.theirs == nil) else { return Choice(side: choice.side) }
            return Choice(side: bins.mine == nil ? .theirs : .mine)
        }
        /// `versions`: mine, theirs, and what the base has.
        func compare<Source, Value: Equatable>(
            _ setting: MergeSetting, _ value: (Source) -> Value, _ time: (Source) -> KDBXTimestamp?, in versions: [Source]
        ) {
            let (mine, theirs) = (versions[0], versions[1])
            let values = (mine: value(mine), theirs: value(theirs))
            guard values.mine != values.theirs else { return }
            let times = (mine: time(mine), theirs: time(theirs))
            let changed = base.map { _ in (mine: values.mine != value(versions[2]), theirs: values.theirs != value(versions[2])) }
            var choice: Choice
            if let changed, changed.theirs, !changed.mine, times.mine == times.theirs {
                choice = Choice(side: .theirs) // not dated: some apps change a setting without its time
            } else {
                choice = Self.compare(MergeTime(times.mine), MergeTime(times.theirs), changed: changed, asking: .edited)
            }
            if setting == .recycleBin { choice = oneBin(choice) }
            choices.append(SettingChoice(setting: setting, side: choice.side, isConflict: choice.conflict != nil, times: times))
        }
        let vaults = [mine, theirs] + [base].compactMap { $0 }
        compare(.name, \.meta.databaseName, \.meta.databaseNameChanged, in: vaults)
        compare(.description, \.meta.databaseDescription, \.meta.databaseDescriptionChanged, in: vaults)
        compare(.defaultUserName, \.meta.defaultUserName, \.meta.defaultUserNameChanged, in: vaults)
        compare(.recycleBin, { [$0.meta.recycleBinEnabled ?? true ? "on" : "off", ($0.meta.recycleBinUUID ?? zeroUUID).uuidString] },
                \.meta.recycleBinChanged, in: vaults)
        compare(.entryTemplates, { $0.meta.entryTemplatesGroup ?? zeroUUID }, \.meta.entryTemplatesGroupChanged, in: vaults)
        compare(.general, \.meta.generalSettings, \.meta.settingsChanged, in: vaults)
        // A cipher this library cannot write (nil) never replaces settings that can be saved.
        if mine.saveSettings != nil, theirs.saveSettings != nil {
            compare(.encryption, { $0.saveSettings.map(EncryptionSettings.init) }, { _ in nil }, in: vaults)
        }
        // Indexed: a hostile file can hold any number of items.
        let items = [mine, theirs, base].map { $0?.meta.customDataByKey ?? [:] }
        for key in items[0].keys.sorted() where items[1][key] != nil {
            compare(.customData(key), { $0[key]?.value }, { $0[key]?.lastModificationTime }, in: items)
        }
        let icons = [mine, theirs, base].map { $0?.meta.customIconsByUUID ?? [:] }
        for uuid in icons[0].keys.sorted(by: { $0.uuidString < $1.uuidString }) where icons[1][uuid] != nil {
            compare(.icon(uuid), { [$0[uuid]?.data ?? [], Array(($0[uuid]?.name ?? "").utf8)] }, { $0[uuid]?.lastModificationTime },
                    in: icons)
        }
        return choices
    }

    /// The settings of the merged vault, on `database`, which is mine: all but the lists of icons (`mergeIcons`).
    func mergeSettings(into database: inout Database, taking sides: [MergeSetting: MergeSide], now: KDBXTimestamp) {
        let other = theirs.database
        let items = [MergeSide.mine: mine.database.meta.customDataByKey, .theirs: other.meta.customDataByKey]
        let positions = Dictionary(
            database.meta.customData.indices.map { (database.meta.customData[$0].key, $0) }, uniquingKeysWith: { first, _ in first })
        for choice in settings {
            let side = sides[choice.setting] ?? choice.side
            let source = tree(side).database
            if choice.setting == .encryption { database.saveSettings = source.saveSettings }
            let time = choice.time(taking: side, now: now)
            if case .customData(let key) = choice.setting, let position = positions[key], var item = items[side]?[key] {
                item.lastModificationTime = time
                database.meta.customData[position] = item
            }
            database.meta.take(choice.setting, from: source.meta, dated: time)
        }
        // Nothing says that an item was removed (no row): what one side lacks is kept, unless this vault removed it.
        let had = Set(mine.database.meta.customData.map(\.key))
        let before = base?.database.meta.customDataByKey ?? [:]
        database.meta.customData += other.meta.customData.filter { !had.contains($0.key) && before[$0.key]?.value != $0.value }
        if MergeTime(other.meta.masterKeyChanged) > MergeTime(mine.database.meta.masterKeyChanged) {
            database.meta.masterKeyChanged = other.meta.masterKeyChanged
            database.meta.masterKeyChangeForceOnce = other.meta.masterKeyChangeForceOnce
        }
        database.saveSettings = database.saveSettings ?? other.saveSettings
        database.formatVersion = max(database.formatVersion, other.formatVersion)
        database.meta.unknown = .merged(mine: database.meta.unknown, theirs: other.meta.unknown, base: base?.database.meta.unknown)
        database.unknown = .merged(mine: database.unknown, theirs: other.unknown, base: base?.database.unknown)
    }

    /// The icons of both sides. One that a side removed goes when nothing in the merged vault uses it: removed there with a
    /// row (4.1, docs/specs/README.md §3), or removed here since the base.
    func mergeIcons(into database: inout Database, taking sides: [MergeSetting: MergeSide], now: KDBXTimestamp) {
        let had = Set(mine.database.meta.customIcons.map(\.uuid)), has = Set(theirs.database.meta.customIcons.map(\.uuid))
        let icons = [MergeSide.mine: mine.database.meta.customIconsByUUID, .theirs: theirs.database.meta.customIconsByUUID]
        var taken: [UUID: CustomIcon] = [:]
        for choice in settings {
            let side = sides[choice.setting] ?? choice.side
            guard case .icon(let uuid) = choice.setting, var icon = icons[side]?[uuid] else { continue }
            icon.lastModificationTime = choice.time(taking: side, now: now)
            taken[uuid] = icon
        }
        // The first of icons that repeat a UUID is the one shown; the others stay as they are.
        database.meta.customIcons = database.meta.customIcons.map { taken.removeValue(forKey: $0.uuid) ?? $0 }
        database.meta.customIcons += theirs.database.meta.customIcons.filter { !had.contains($0.uuid) }
        let before = Set(base?.database.meta.customIcons.map(\.uuid) ?? [])
        let used = database.usedIcons
        database.meta.customIcons.removeAll { icon in
            let removedThere = had.contains(icon.uuid) && !has.contains(icon.uuid) && theirs.deletions[icon.uuid] != nil
            let removedHere = !had.contains(icon.uuid) && (mine.deletions[icon.uuid] != nil || before.contains(icon.uuid))
            return (removedThere || removedHere) && !used.contains(icon.uuid)
        }
    }
}

/// What decides how the file is encrypted, for comparison: the salt or seed `S` changes at every save.
private struct EncryptionSettings: Equatable {
    let cipher: KDBXSaveSettings.Cipher
    let compression: OuterHeader.CompressionAlgorithm
    let kdf: [VariantDictionary.Item]
    let publicCustomData: VariantDictionary?
    let unknown: [[HeaderField]]

    init(_ settings: KDBXSaveSettings) {
        cipher = settings.cipher
        compression = settings.compression
        kdf = settings.kdfParameters.items.filter { $0.key != "S" }.sorted { $0.key < $1.key }
        publicCustomData = settings.publicCustomData
        unknown = [settings.unknownOuterFields, settings.unknownInnerFields]
    }
}

/// The settings `Meta/SettingsChanged` dates.
struct GeneralSettings: Equatable {
    var color: String
    var maintenanceHistoryDays: UInt32?
    var historyMaxItems: Int32?
    var historyMaxSize: Int64?
    var keyChangeRecommended: Int64?
    var keyChangeForced: Int64?
    var protection: MemoryProtection?

    static func == (lhs: Self, rhs: Self) -> Bool {
        func flags(_ protection: MemoryProtection?) -> [Bool] {
            // Absent flags as KDBX-NOTES G26: the password only.
            [protection?.protectTitle ?? false, protection?.protectUserName ?? false, protection?.protectPassword ?? true,
             protection?.protectURL ?? false, protection?.protectNotes ?? false]
        }
        return lhs.color == rhs.color && lhs.maintenanceHistoryDays == rhs.maintenanceHistoryDays
            && lhs.historyMaxItems == rhs.historyMaxItems && lhs.historyMaxSize == rhs.historyMaxSize
            && lhs.keyChangeRecommended == rhs.keyChangeRecommended && lhs.keyChangeForced == rhs.keyChangeForced
            && flags(lhs.protection) == flags(rhs.protection)
    }
}

extension Meta {
    fileprivate var customDataByKey: [String: CustomDataItem] {
        Dictionary(customData.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
    }

    fileprivate var customIconsByUUID: [UUID: CustomIcon] {
        Dictionary(customIcons.map { ($0.uuid, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Takes one setting of `source`, with this change time.
    fileprivate mutating func take(_ setting: MergeSetting, from source: Meta, dated time: KDBXTimestamp?) {
        switch setting {
        case .name:
            (databaseName, databaseNameChanged) = (source.databaseName, time)
        case .description:
            (databaseDescription, databaseDescriptionChanged) = (source.databaseDescription, time)
        case .defaultUserName:
            (defaultUserName, defaultUserNameChanged) = (source.defaultUserName, time)
        case .recycleBin:
            (recycleBinEnabled, recycleBinUUID) = (source.recycleBinEnabled, source.recycleBinUUID)
            recycleBinChanged = time
        case .entryTemplates:
            (entryTemplatesGroup, entryTemplatesGroupChanged) = (source.entryTemplatesGroup, time)
        case .general:
            (generalSettings, settingsChanged) = (source.generalSettings, time)
        case .encryption, .customData, .icon:
            break // not one element of `Meta`: `mergeSettings`, `mergeIcons`
        }
    }

    var generalSettings: GeneralSettings {
        get {
            GeneralSettings(
                color: color, maintenanceHistoryDays: maintenanceHistoryDays, historyMaxItems: historyMaxItems,
                historyMaxSize: historyMaxSize, keyChangeRecommended: masterKeyChangeRecommended,
                keyChangeForced: masterKeyChangeForced, protection: memoryProtection)
        }
        set {
            color = newValue.color
            maintenanceHistoryDays = newValue.maintenanceHistoryDays
            historyMaxItems = newValue.historyMaxItems
            historyMaxSize = newValue.historyMaxSize
            masterKeyChangeRecommended = newValue.keyChangeRecommended
            masterKeyChangeForced = newValue.keyChangeForced
            let unknown = memoryProtection?.unknown
            memoryProtection = newValue.protection
            if let unknown, !unknown.isEmpty, memoryProtection?.unknown.isEmpty != false {
                memoryProtection = memoryProtection ?? MemoryProtection()
                memoryProtection?.unknown = unknown
            }
        }
    }
}
