import AppKit
import CoreServices
import FSCore
import FSUIKit

/// A single item's Get Info panel: icon/name, the 7 label-color swatches,
/// and the classic Snow Leopard set of collapsible sections — General,
/// More Info, Name & Extension, Open with, and Sharing & Permissions.
/// (Real Finder also has a Preview section; that's the one deliberate
/// scope trim left, since it would duplicate Quick Look.)
public final class GetInfoWindowController: NSWindowController {
    private var fileItem: FileItem
    private let sizeCalculator = FolderSizeCalculator()

    private let iconView = NSImageView()
    private let nameField = NSTextField(labelWithString: "")
    private var swatches: [ColorSwatchView] = []

    private let disclosureButton = NSButton()
    private let generalContentView = NSStackView()

    private let kindValueField = NSTextField(labelWithString: "")
    private let sizeValueField = NSTextField(labelWithString: "")
    private let whereValueField = NSTextField(labelWithString: "")
    private let createdValueField = NSTextField(labelWithString: "")
    private let modifiedValueField = NSTextField(labelWithString: "")

    private let moreInfoDisclosureButton = NSButton()
    private let moreInfoContentView = NSStackView()
    private let lastOpenedValueField = NSTextField(labelWithString: "")

    private let nameExtDisclosureButton = NSButton()
    private let nameExtContentView = NSStackView()
    private let nameExtField = NSTextField()
    private let hideExtensionCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)

    private let openWithDisclosureButton = NSButton()
    private let openWithContentView = NSStackView()
    private var openWithHeaderRow: NSView?
    private let openWithPopup = NSPopUpButton()
    private let changeAllButton = NSButton()
    private var openWithAppURLs: [URL] = []

    private let sharingDisclosureButton = NSButton()
    private let sharingContentView = NSStackView()
    private let ownerNameField = NSTextField(labelWithString: "")
    private let ownerPermissionPopup = NSPopUpButton()
    private let groupNameField = NSTextField(labelWithString: "")
    private let groupPermissionPopup = NSPopUpButton()
    private let everyoneLabel = NSTextField(labelWithString: NSLocalizedString("everyone", comment: "Get Info パネル: 共有設定の「その他」行のラベル"))
    private let everyonePermissionPopup = NSPopUpButton()

    private var mainStack: NSStackView!

    /// 最後に読み込んだ値。まだ読み込み中なら nil
    private var snapshot: InfoSnapshot?
    /// 読み込みの世代番号。名前変更などで読み直したとき、古い結果を捨てるため
    private var loadGeneration = 0
    private var sizeCalculationStarted = false

    /// 情報ウインドウの幅（Snow Leopard の情報ウインドウに合わせた値）
    private static let panelWidth: CGFloat = 290

    public init(fileItem: FileItem) {
        self.fileItem = fileItem
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 320),
            styleMask: [.titled, .closable, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        // タイトルはまずディスクに触らないパス末尾で出し、読み込み後に表示名へ差し替える
        let titleFormat = NSLocalizedString("%@ Info", comment: "Get Info パネルのタイトル（%@=ファイル名）")
        panel.title = String(format: titleFormat, fileItem.url.lastPathComponent)
        panel.isReleasedWhenClosed = false
        super.init(window: panel)

        buildUI()
        showPlaceholders()
        window?.setContentSize(mainStack.fittingSize)
        reload()
    }

    /// NAS 上のファイルだと種類・日付・アクセス権・「このアプリケーションで開く」の
    /// 候補の取得がそれぞれ数秒かかることがあり、以前はそれを全部メインスレッドで
    /// 順番に待っていたためレインボーカーソルが10秒ほど出ていた。
    /// ウインドウは先に出しておき、値はバックグラウンドで集めてから一度に反映する。
    private func reload() {
        loadGeneration += 1
        let generation = loadGeneration
        let url = fileItem.url
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let snapshot = InfoSnapshot.load(url)
            DispatchQueue.main.async {
                guard let self, self.loadGeneration == generation else { return }
                self.apply(snapshot)
            }
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        sizeCalculator.cancel()
    }

    private func buildUI() {
        guard let window else { return }

        // アイコンも NAS だと取得が遅いので、仮のアイコン → 本物の順で表示する
        IconCache.icon(for: fileItem.url) { [weak self] image in
            self?.iconView.image = image
        }
        iconView.translatesAutoresizingMaskIntoConstraints = false

        // 太字(bold)だと15ptでは重く見えたので、一段細い semibold にする
        nameField.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        nameField.alignment = .center
        nameField.lineBreakMode = .byTruncatingMiddle
        nameField.maximumNumberOfLines = 1
        // 中身の幅のまま中央寄せすると、ラベル内側の余白ぶん右にずれて見えていた。
        // ヘッダの幅いっぱいに広げて、文字そのものを中央揃えにする。
        nameField.translatesAutoresizingMaskIntoConstraints = false
        nameField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let headerStack = NSStackView(views: [iconView, nameField])
        headerStack.orientation = .vertical
        headerStack.spacing = 6
        headerStack.alignment = .centerX
        iconView.widthAnchor.constraint(equalToConstant: 64).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 64).isActive = true
        nameField.widthAnchor.constraint(equalTo: headerStack.widthAnchor).isActive = true

        let swatchRow = NSStackView(views: LabelColor.allCases.map { color in
            let swatch = ColorSwatchView(frame: NSRect(x: 0, y: 0, width: 18, height: 18))
            swatch.widthAnchor.constraint(equalToConstant: 18).isActive = true
            swatch.heightAnchor.constraint(equalToConstant: 18).isActive = true
            swatch.color = color
            swatch.onClick = { [weak self] in self?.applyLabelColor(color) }
            swatches.append(swatch)
            return swatch
        })
        swatchRow.orientation = .horizontal
        swatchRow.spacing = 4

        let generalHeaderRow = makeSectionHeader(
            title: NSLocalizedString("General", comment: "Get Info パネル: 一般セクションの見出し"),
            button: disclosureButton, action: #selector(toggleGeneralSection)
        )
        generalContentView.orientation = .vertical
        generalContentView.alignment = .leading
        generalContentView.spacing = 4
        generalContentView.addArrangedSubview(makeRow(
            label: NSLocalizedString("Kind:", comment: "Get Info パネル: 種類のラベル"), value: kindValueField
        ))
        generalContentView.addArrangedSubview(makeRow(
            label: NSLocalizedString("Size:", comment: "Get Info パネル: サイズのラベル"), value: sizeValueField
        ))
        generalContentView.addArrangedSubview(makeRow(
            label: NSLocalizedString("Where:", comment: "Get Info パネル: 場所のラベル"), value: whereValueField
        ))
        generalContentView.addArrangedSubview(makeRow(
            label: NSLocalizedString("Created:", comment: "Get Info パネル: 作成日のラベル"), value: createdValueField
        ))
        generalContentView.addArrangedSubview(makeRow(
            label: NSLocalizedString("Modified:", comment: "Get Info パネル: 変更日のラベル"), value: modifiedValueField
        ))

        let moreInfoHeaderRow = makeSectionHeader(
            title: NSLocalizedString("More Info", comment: "Get Info パネル: その他の情報セクションの見出し"),
            button: moreInfoDisclosureButton, action: #selector(toggleMoreInfoSection)
        )
        moreInfoContentView.orientation = .vertical
        moreInfoContentView.alignment = .leading
        moreInfoContentView.spacing = 4
        moreInfoContentView.addArrangedSubview(makeRow(
            label: NSLocalizedString("Last opened:", comment: "Get Info パネル: 最終起動日のラベル"), value: lastOpenedValueField
        ))

        let nameExtHeaderRow = makeSectionHeader(
            title: NSLocalizedString("Name & Extension", comment: "Get Info パネル: 名前と拡張子セクションの見出し"),
            button: nameExtDisclosureButton, action: #selector(toggleNameExtSection)
        )
        nameExtField.font = NSFont.systemFont(ofSize: 11)
        nameExtField.isEditable = true
        nameExtField.isBordered = true
        nameExtField.delegate = self
        hideExtensionCheckbox.title = NSLocalizedString("Hide extension", comment: "Get Info パネル: 拡張子を隠すチェックボックス")
        hideExtensionCheckbox.font = NSFont.systemFont(ofSize: 11)
        hideExtensionCheckbox.target = self
        hideExtensionCheckbox.action = #selector(toggleHideExtension)
        nameExtContentView.orientation = .vertical
        nameExtContentView.alignment = .leading
        nameExtContentView.spacing = 6
        nameExtContentView.addArrangedSubview(nameExtField)
        nameExtContentView.addArrangedSubview(hideExtensionCheckbox)
        nameExtField.widthAnchor.constraint(equalTo: nameExtContentView.widthAnchor).isActive = true

        let openWithHeaderRow = makeSectionHeader(
            title: NSLocalizedString("Open with", comment: "Get Info パネル: このアプリケーションで開くセクションの見出し"),
            button: openWithDisclosureButton, action: #selector(toggleOpenWithSection)
        )
        changeAllButton.title = NSLocalizedString("Change All…", comment: "Get Info パネル: すべて変更ボタン")
        changeAllButton.bezelStyle = .rounded
        changeAllButton.font = NSFont.systemFont(ofSize: 11)
        changeAllButton.target = self
        changeAllButton.action = #selector(changeAllApplications)
        openWithContentView.orientation = .vertical
        openWithContentView.alignment = .leading
        openWithContentView.spacing = 6
        openWithContentView.addArrangedSubview(openWithPopup)
        openWithContentView.addArrangedSubview(changeAllButton)
        openWithPopup.widthAnchor.constraint(equalTo: openWithContentView.widthAnchor).isActive = true

        let sharingHeaderRow = makeSectionHeader(
            title: NSLocalizedString("Sharing & Permissions", comment: "Get Info パネル: 共有とアクセス権セクションの見出し"),
            button: sharingDisclosureButton, action: #selector(toggleSharingSection)
        )
        for popup in [ownerPermissionPopup, groupPermissionPopup, everyonePermissionPopup] {
            popup.removeAllItems()
            popup.addItems(withTitles: SimplePermission.allCases.map(\.title))
            popup.target = self
            popup.action = #selector(permissionChanged(_:))
            popup.font = NSFont.systemFont(ofSize: 11)
        }
        ownerPermissionPopup.tag = 0
        groupPermissionPopup.tag = 1
        everyonePermissionPopup.tag = 2
        for field in [ownerNameField, groupNameField, everyoneLabel] {
            field.font = NSFont.systemFont(ofSize: 11)
            field.lineBreakMode = .byTruncatingMiddle
        }
        let permissionGrid = NSGridView(views: [
            [ownerNameField, ownerPermissionPopup],
            [groupNameField, groupPermissionPopup],
            [everyoneLabel, everyonePermissionPopup],
        ])
        permissionGrid.rowSpacing = 4
        permissionGrid.columnSpacing = 8
        sharingContentView.orientation = .vertical
        sharingContentView.alignment = .leading
        sharingContentView.addArrangedSubview(permissionGrid)

        mainStack = NSStackView(views: [
            headerStack, swatchRow, NSBox.separatorBox(),
            generalHeaderRow, generalContentView, NSBox.separatorBox(),
            moreInfoHeaderRow, moreInfoContentView, NSBox.separatorBox(),
            nameExtHeaderRow, nameExtContentView, NSBox.separatorBox(),
            openWithHeaderRow, openWithContentView, NSBox.separatorBox(),
            sharingHeaderRow, sharingContentView,
        ])
        mainStack.orientation = .vertical
        mainStack.alignment = .leading
        mainStack.spacing = 10
        mainStack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        // 以前は中身の最小サイズ（fittingSize）まで縮んでしまい、ラベル色の丸や
        // 「場所」のパスが右端で切れていた。Snow Leopard の情報ウインドウに近い
        // 固定幅にして、各セクションを内側の幅いっぱいに広げる。
        mainStack.widthAnchor.constraint(equalToConstant: Self.panelWidth).isActive = true
        let innerWidth = Self.panelWidth - 32 // edgeInsets の左右 16pt ずつ
        for view in mainStack.arrangedSubviews where view !== swatchRow {
            view.widthAnchor.constraint(equalToConstant: innerWidth).isActive = true
        }
        swatchRow.widthAnchor.constraint(lessThanOrEqualToConstant: innerWidth).isActive = true
        // 値の行も幅いっぱいにして、長すぎる値は途中を「…」で省略させる
        for content in [generalContentView, moreInfoContentView] {
            for row in content.arrangedSubviews {
                row.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
            }
        }

        // 「このアプリケーションで開く」は普通のフォルダには出さない（本物の
        // Finder と同じ）。フォルダかどうかは読み込み後に分かるので、ここでは
        // 隠しておいて apply(_:) で必要なら出す。
        self.openWithHeaderRow = openWithHeaderRow
        openWithHeaderRow.isHidden = true
        openWithContentView.isHidden = true

        let contentView = NSView()
        contentView.addSubview(mainStack)
        NSLayoutConstraint.activate([
            mainStack.topAnchor.constraint(equalTo: contentView.topAnchor),
            mainStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            mainStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            mainStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])
        window.contentView = contentView
    }

    private func makeSectionHeader(title: String, button: NSButton, action: Selector) -> NSStackView {
        button.setButtonType(.pushOnPushOff)
        button.bezelStyle = .disclosure
        button.title = ""
        button.state = .on
        button.target = self
        button.action = action

        let label = NSTextField(labelWithString: title)
        label.font = NSFont.boldSystemFont(ofSize: 11)

        let row = NSStackView(views: [button, label])
        row.orientation = .horizontal
        row.spacing = 2
        row.alignment = .centerY
        return row
    }

    private func makeRow(label: String, value: NSTextField) -> NSView {
        let labelField = NSTextField(labelWithString: label)
        labelField.font = NSFont.systemFont(ofSize: 11)
        labelField.textColor = .secondaryLabelColor
        labelField.alignment = .right
        labelField.widthAnchor.constraint(equalToConstant: 60).isActive = true

        value.font = NSFont.systemFont(ofSize: 11)
        value.lineBreakMode = .byTruncatingMiddle
        // 行の幅に収まらないときは値の側を縮めて省略表示にする
        value.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let row = NSStackView(views: [labelField, value])
        row.orientation = .horizontal
        row.alignment = .firstBaseline
        row.spacing = 6
        return row
    }

    /// 読み込みが終わるまでの仮表示（ディスクに触らない値だけ）
    private func showPlaceholders() {
        let loading = NSLocalizedString("Calculating…", comment: "フォルダサイズ計算中の表示")
        nameField.stringValue = fileItem.url.lastPathComponent
        nameExtField.stringValue = fileItem.url.lastPathComponent
        whereValueField.stringValue = fileItem.url.deletingLastPathComponent().path
        for field in [kindValueField, sizeValueField, createdValueField, modifiedValueField, lastOpenedValueField] {
            field.stringValue = loading
        }
        for popup in [ownerPermissionPopup, groupPermissionPopup, everyonePermissionPopup] {
            popup.isEnabled = false
        }
    }

    /// バックグラウンドで集めた値を画面に反映する（メインスレッド）
    private func apply(_ snapshot: InfoSnapshot) {
        self.snapshot = snapshot
        let titleFormat = NSLocalizedString("%@ Info", comment: "Get Info パネルのタイトル（%@=ファイル名）")
        window?.title = String(format: titleFormat, snapshot.name)
        nameField.stringValue = snapshot.name
        nameExtField.stringValue = snapshot.name
        kindValueField.stringValue = snapshot.kind ?? (
            snapshot.isBrowsable
                ? NSLocalizedString("Folder", comment: "Get Info パネル: 種類（フォルダ）")
                : NSLocalizedString("Document", comment: "Get Info パネル: 種類（不明なファイル）")
        )

        if snapshot.isBrowsable {
            // フォルダの合計サイズはもともと別スレッドで計算している
            if !sizeCalculationStarted {
                sizeCalculationStarted = true
                sizeCalculator.calculate(fileItem.url) { [weak self] bytes in
                    self?.sizeValueField.stringValue = ByteCountFormatter.getInfo.string(fromByteCount: bytes)
                }
            }
        } else if let size = snapshot.fileSize {
            sizeValueField.stringValue = ByteCountFormatter.getInfo.string(fromByteCount: Int64(size))
        } else {
            sizeValueField.stringValue = "—"
        }

        func format(_ date: Date?) -> String {
            date.map { DateFormatter.getInfo.string(from: $0) } ?? "—"
        }
        createdValueField.stringValue = format(snapshot.created)
        modifiedValueField.stringValue = format(snapshot.modified)
        lastOpenedValueField.stringValue = format(snapshot.lastOpened)
        hideExtensionCheckbox.state = snapshot.hidesExtension ? .on : .off

        updateSwatchSelection(snapshot.labelColor)
        applyOpenWith(snapshot)
        applySharing(snapshot)
        resizeKeepingTopLeft()
    }

    private func applyOpenWith(_ snapshot: InfoSnapshot) {
        // 普通のフォルダには「このアプリケーションで開く」を出さない
        let showsOpenWith = !(snapshot.isBrowsable && !snapshot.isPackage)
        openWithHeaderRow?.isHidden = !showsOpenWith
        openWithContentView.isHidden = !showsOpenWith || openWithDisclosureButton.state == .off
        guard showsOpenWith else { return }

        openWithAppURLs = snapshot.openWithApps.map(\.url)
        openWithPopup.removeAllItems()
        for app in snapshot.openWithApps {
            let item = NSMenuItem(title: app.name, action: nil, keyEquivalent: "")
            openWithPopup.menu?.addItem(item)
            IconCache.icon(for: app.url) { image in
                let icon = image.copy() as? NSImage ?? image
                icon.size = NSSize(width: 16, height: 16)
                item.image = icon
            }
        }
        if let defaultURL = snapshot.defaultApp, let index = openWithAppURLs.firstIndex(of: defaultURL) {
            openWithPopup.selectItem(at: index)
        }
    }

    private func applySharing(_ snapshot: InfoSnapshot) {
        ownerNameField.stringValue = snapshot.ownerName
        groupNameField.stringValue = snapshot.groupName
        let mode = snapshot.mode
        ownerPermissionPopup.selectItem(at: SimplePermission.from(bits: (mode >> 6) & 0o7).rawValue)
        groupPermissionPopup.selectItem(at: SimplePermission.from(bits: (mode >> 3) & 0o7).rawValue)
        everyonePermissionPopup.selectItem(at: SimplePermission.from(bits: mode & 0o7).rawValue)
        for popup in [ownerPermissionPopup, groupPermissionPopup, everyonePermissionPopup] {
            popup.isEnabled = true
        }
    }

    /// 読み込み後にセクションの表示/非表示が変わって高さが変わるので、
    /// ウインドウの左上を動かさずに高さだけ合わせる
    private func resizeKeepingTopLeft() {
        guard let window else { return }
        let topLeft = NSPoint(x: window.frame.minX, y: window.frame.maxY)
        window.setContentSize(mainStack.fittingSize)
        window.setFrameTopLeftPoint(topLeft)
    }

    private func updateSwatchSelection(_ current: LabelColor) {
        for swatch in swatches {
            swatch.isSelectedSwatch = swatch.color == current
        }
    }

    private func applyLabelColor(_ color: LabelColor) {
        do {
            try fileItem.setLabelColor(color)
            updateSwatchSelection(color)
        } catch {
            NSLog("AquaFinder: setLabelColor failed: \(error)")
        }
    }

    @objc private func toggleGeneralSection() {
        generalContentView.isHidden = disclosureButton.state == .off
    }

    @objc private func toggleMoreInfoSection() {
        moreInfoContentView.isHidden = moreInfoDisclosureButton.state == .off
    }

    @objc private func toggleNameExtSection() {
        nameExtContentView.isHidden = nameExtDisclosureButton.state == .off
    }

    @objc private func toggleOpenWithSection() {
        openWithContentView.isHidden = openWithDisclosureButton.state == .off
    }

    @objc private func toggleSharingSection() {
        sharingContentView.isHidden = sharingDisclosureButton.state == .off
    }

    @objc private func toggleHideExtension() {
        var url = fileItem.url
        var values = URLResourceValues()
        values.hasHiddenExtension = hideExtensionCheckbox.state == .on
        try? url.setResourceValues(values)
        IconCache.icon(for: fileItem.url) { [weak self] image in
            self?.iconView.image = image
        }
    }

    @objc private func changeAllApplications() {
        let index = openWithPopup.indexOfSelectedItem
        guard index >= 0, index < openWithAppURLs.count,
              let typeID = (try? fileItem.url.resourceValues(forKeys: [.typeIdentifierKey]))?.typeIdentifier,
              let bundleID = Bundle(url: openWithAppURLs[index])?.bundleIdentifier
        else { return }
        LSSetDefaultRoleHandlerForContentType(typeID as CFString, .all, bundleID as CFString)
    }

    @objc private func permissionChanged(_ sender: NSPopUpButton) {
        guard let selected = SimplePermission(rawValue: sender.indexOfSelectedItem),
              let snapshot else { return }
        let currentMode = snapshot.mode
        let bits = selected.bits(isDirectory: snapshot.isBrowsable)
        var newMode = currentMode
        switch sender.tag {
        case 0: newMode = (currentMode & ~(0o7 << 6)) | (bits << 6)
        case 1: newMode = (currentMode & ~(0o7 << 3)) | (bits << 3)
        case 2: newMode = (currentMode & ~0o7) | bits
        default: return
        }
        if (try? FileManager.default.setAttributes([.posixPermissions: newMode], ofItemAtPath: fileItem.url.path)) != nil {
            self.snapshot?.mode = newMode
        }
    }
}

extension GetInfoWindowController: NSTextFieldDelegate {
    public func controlTextDidEndEditing(_ obj: Notification) {
        guard let textField = obj.object as? NSTextField, textField === nameExtField else { return }
        let newName = textField.stringValue
        let currentName = snapshot?.name ?? fileItem.url.lastPathComponent
        guard newName != currentName else { return }
        guard let destination = try? FileOperations.rename(fileItem.url, to: newName) else {
            textField.stringValue = currentName
            return
        }
        fileItem = FileItem(url: destination)
        reload()
    }
}

/// 情報ウインドウに表示する値をまとめたもの。ファイルシステムへのアクセスは
/// すべて load(_:) の中（バックグラウンドスレッド）で済ませ、メインスレッドでは
/// 出来上がった値を並べるだけにする。
private struct InfoSnapshot {
    var name: String
    var kind: String?
    var isBrowsable: Bool
    var isPackage: Bool
    var fileSize: Int?
    var created: Date?
    var modified: Date?
    var lastOpened: Date?
    var hidesExtension: Bool
    var labelColor: LabelColor
    var openWithApps: [(url: URL, name: String)]
    var defaultApp: URL?
    var ownerName: String
    var groupName: String
    var mode: Int

    static func load(_ url: URL) -> InfoSnapshot {
        // 1回の問い合わせでまとめて取る（NAS では往復の回数がそのまま待ち時間になる）
        let keys: Set<URLResourceKey> = [
            .localizedNameKey, .localizedTypeDescriptionKey, .isDirectoryKey, .isPackageKey,
            .fileSizeKey, .creationDateKey, .contentModificationDateKey, .contentAccessDateKey,
            .hasHiddenExtensionKey,
        ]
        let values = try? url.resourceValues(forKeys: keys)
        let isDirectory = values?.isDirectory ?? false
        let isPackage = values?.isPackage ?? false
        let isBrowsable = isDirectory && !isPackage

        // 普通のフォルダでは「このアプリケーションで開く」を出さないので、問い合わせ自体を省く
        var apps: [(url: URL, name: String)] = []
        var defaultApp: URL?
        if !isBrowsable {
            let candidates = (LSCopyApplicationURLsForURL(url as CFURL, .all)?.takeRetainedValue() as? [URL]) ?? []
            apps = candidates
                .map { appURL in
                    let name = (try? appURL.resourceValues(forKeys: [.localizedNameKey]))?.localizedName
                        ?? appURL.deletingPathExtension().lastPathComponent
                    return (url: appURL, name: name)
                }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            defaultApp = NSWorkspace.shared.urlForApplication(toOpen: url)
        }

        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)

        return InfoSnapshot(
            name: values?.localizedName ?? url.lastPathComponent,
            kind: values?.localizedTypeDescription,
            isBrowsable: isBrowsable,
            isPackage: isPackage,
            fileSize: values?.fileSize,
            created: values?.creationDate,
            modified: values?.contentModificationDate,
            lastOpened: values?.contentAccessDate,
            hidesExtension: values?.hasHiddenExtension ?? false,
            labelColor: FileItem(url: url).labelColor,
            openWithApps: apps,
            defaultApp: defaultApp,
            ownerName: attrs?[.ownerAccountName] as? String ?? "",
            groupName: attrs?[.groupOwnerAccountName] as? String ?? "",
            mode: (attrs?[.posixPermissions] as? NSNumber)?.intValue ?? 0
        )
    }
}

/// Classic Finder's simplified 3-way Sharing & Permissions choices — full
/// POSIX bits and ACL entries exist underneath, but this is what's
/// actually surfaced in the UI, matching how the rest of Get Info already
/// scopes to "what's actually looked at most" rather than every field.
private enum SimplePermission: Int, CaseIterable {
    case readWrite = 0
    case readOnly = 1
    case noAccess = 2

    var title: String {
        switch self {
        case .readWrite: return NSLocalizedString("Read & Write", comment: "Get Info パネル: アクセス権「読み/書き」")
        case .readOnly: return NSLocalizedString("Read Only", comment: "Get Info パネル: アクセス権「読み出しのみ」")
        case .noAccess: return NSLocalizedString("No Access", comment: "Get Info パネル: アクセス権「アクセス不可」")
        }
    }

    func bits(isDirectory: Bool) -> Int {
        switch self {
        case .readWrite: return isDirectory ? 0o7 : 0o6
        case .readOnly: return isDirectory ? 0o5 : 0o4
        case .noAccess: return 0
        }
    }

    static func from(bits: Int) -> SimplePermission {
        switch bits {
        case 0o7, 0o6: return .readWrite
        case 0o5, 0o4: return .readOnly
        default: return .noAccess
        }
    }
}

private extension NSBox {
    static func separatorBox() -> NSBox {
        let box = NSBox()
        box.boxType = .separator
        return box
    }
}

private extension ByteCountFormatter {
    static let getInfo: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()
}

private extension DateFormatter {
    static let getInfo: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()
}
