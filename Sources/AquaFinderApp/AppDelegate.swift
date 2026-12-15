import AppKit
import FSCore
import FSWindow

final class AppDelegate: NSObject, NSApplicationDelegate, AppWindowOpening {
    // 複数ウィンドウ対応: 開いている全ての MainWindowController を保持する。
    // File/Edit/Go メニューの各アクションは target を nil のままにしてあり、
    // AppKit の標準レスポンダチェーン（firstResponder → … → window →
    // windowController → NSApp）経由で「今キーになっているウィンドウ」に
    // 自動的に届く。New Window だけはウィンドウ単位ではなくアプリ単位の
    // アクションなので、唯一 target を self（AppDelegate）に固定する。
    private var mainWindowControllers: [MainWindowController] = []
    // GetInfoWindowController と同様、使い回す単一インスタンス。
    private lazy var preferencesWindowController = PreferencesWindowController()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Snow Leopard predates Dark Mode; force the classic Aqua appearance
        // so all later custom drawing (sidebar gradients, etc.) has one
        // consistent baseline regardless of the host OS's current theme.
        NSApp.appearance = NSAppearance(named: .aqua)

        setUpMainMenu()
        openNewWindow(rootURL: FileManager.default.homeDirectoryForCurrentUser)

        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    /// 新規ウィンドウを1つ開く。File > New Window（常にホーム）と、フォルダの
    /// 右クリックメニュー「別ウィンドウで開く」（指定フォルダ）の両方から呼ばれる。
    func openNewWindow(rootURL: URL) {
        let controller = MainWindowController(rootURL: rootURL)
        if let frontWindow = mainWindowControllers.last?.window {
            // 2つ目以降は完全に重ならないよう少しずらして配置する。
            let cascadePoint = frontWindow.cascadeTopLeft(from: .zero)
            controller.window?.cascadeTopLeft(from: cascadePoint)
        }
        mainWindowControllers.append(controller)

        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: controller.window, queue: .main
        ) { [weak self, weak controller] _ in
            guard let self, let controller else { return }
            self.mainWindowControllers.removeAll { $0 === controller }
        }

        controller.showWindow(nil)
    }

    /// ファイル ▸ すべてを閉じる（⌘⌥W）
    @objc private func closeAllWindows(_ sender: Any?) {
        for controller in mainWindowControllers {
            controller.window?.performClose(nil)
        }
    }

    /// ウインドウメニュー: しまう（⌘M）/ 拡大・縮小 / すべてを手前に移動
    private func makeWindowMenu() -> NSMenu {
        let menu = NSMenu(title: NSLocalizedString("Window", comment: "メニューバー: Window"))
        menu.addItem(withTitle: NSLocalizedString("Minimize", comment: "Windowメニュー: しまう"),
                     action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        menu.addItem(withTitle: NSLocalizedString("Zoom", comment: "Windowメニュー: 拡大/縮小"),
                     action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: NSLocalizedString("Bring All to Front", comment: "Windowメニュー: すべてを手前に移動"),
                     action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        return menu
    }

    @objc private func newWindow(_ sender: Any?) {
        openNewWindow(rootURL: FileManager.default.homeDirectoryForCurrentUser)
    }

    @objc private func showPreferences(_ sender: Any?) {
        preferencesWindowController.showWindow(nil)
        preferencesWindowController.window?.makeKeyAndOrderFront(nil)
    }

    private func setUpMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        let preferencesItem = NSMenuItem(
            title: NSLocalizedString("Preferences…", comment: "アプリメニュー: 環境設定"),
            action: #selector(showPreferences(_:)), keyEquivalent: ","
        )
        preferencesItem.target = self
        appMenu.addItem(preferencesItem)
        appMenu.addItem(.separator())
        let quitFormat = NSLocalizedString("Quit %@", comment: "アプリメニュー: 終了（%@はアプリ名、翻訳しない）")
        appMenu.addItem(
            withTitle: String(format: quitFormat, "AquaFinder"),
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenuItem.submenu = appMenu

        let fileMenuItem = NSMenuItem()
        mainMenu.addItem(fileMenuItem)
        fileMenuItem.submenu = makeFileMenu()

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        editMenuItem.submenu = makeEditMenu()

        let viewMenuItem = NSMenuItem()
        mainMenu.addItem(viewMenuItem)
        viewMenuItem.submenu = makeViewMenu()

        let goMenuItem = NSMenuItem()
        mainMenu.addItem(goMenuItem)
        goMenuItem.submenu = makeGoMenu()

        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = makeWindowMenu()
        windowMenuItem.submenu = windowMenu

        NSApp.mainMenu = mainMenu
        // 開いているウインドウの一覧を AppKit が自動でこのメニューに追加する
        NSApp.windowsMenu = windowMenu
    }

    private func makeFileMenu() -> NSMenu {
        let menu = NSMenu(title: NSLocalizedString("File", comment: "メニューバー: File"))

        // target は nil のまま — レスポンダチェーン経由で「今キーになっている
        // ウィンドウ」の MainWindowController に自動的に届く。単一インスタンスに
        // 固定していた旧実装は、複数ウィンドウ下では常に最初のウィンドウにしか
        // コマンドが効かない致命的なバグだった。
        func addItem(_ title: String, action: Selector, keyEquivalent: String, modifiers: NSEvent.ModifierFlags = [.command]) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
            item.keyEquivalentModifierMask = modifiers
            menu.addItem(item)
        }

        let newWindowItem = NSMenuItem(
            title: NSLocalizedString("New Window", comment: "Fileメニュー: 新規ウィンドウ"),
            action: #selector(newWindow(_:)), keyEquivalent: "n"
        )
        newWindowItem.target = self
        menu.addItem(newWindowItem)
        addItem(
            NSLocalizedString("New Folder", comment: "Fileメニュー: 新規フォルダ"),
            action: #selector(MainWindowController.newFolder(_:)), keyEquivalent: "n", modifiers: [.command, .shift]
        )
        // Snow Leopard Finder's File menu has Open right after New Folder,
        // ahead of the separator before Get Info — matches that order.
        addItem(
            NSLocalizedString("Open", comment: "Fileメニュー: 開く"),
            action: #selector(MainWindowController.openSelection(_:)), keyEquivalent: "o"
        )
        menu.addItem(.separator())
        addItem(
            NSLocalizedString("Get Info", comment: "Fileメニュー: 情報を見る"),
            action: #selector(MainWindowController.showInfoForSelection(_:)), keyEquivalent: "i"
        )
        addItem(
            NSLocalizedString("Quick Look", comment: "Fileメニュー: クイックルック"),
            action: #selector(MainWindowController.toggleQuickLook(_:)), keyEquivalent: "y"
        )
        addItem(
            NSLocalizedString("Duplicate", comment: "Fileメニュー: 複製"),
            action: #selector(MainWindowController.duplicateSelection(_:)), keyEquivalent: "d"
        )
        addItem(
            NSLocalizedString("Make Alias", comment: "Fileメニュー: エイリアスを作成"),
            action: #selector(MainWindowController.makeAliasOfSelection(_:)), keyEquivalent: "l"
        )
        addItem(
            NSLocalizedString("Show Original", comment: "Fileメニュー: オリジナルを表示"),
            action: #selector(MainWindowController.showOriginalOfSelection(_:)), keyEquivalent: "r"
        )
        addItem(
            NSLocalizedString("Rename", comment: "Fileメニュー: 名称変更"),
            action: #selector(MainWindowController.renameSelection(_:)), keyEquivalent: "\r", modifiers: []
        )
        menu.addItem(.separator())
        addItem(
            // 当初⌘⌥↑（矢印キーのfunction key文字＋Option）を割り当てたが、
            // 実機で押下しても発火しなかった（メニューをクリックすれば
            // 動く一方でショートカットキーだけ反応しない）。⌘⌥Uに変えて
            // 一旦解決したが、Optionキーに慣れていない人には覚えにくいと
            // 指摘を受け、プレーンな⌘U（U = "Up"）に単純化した。
            NSLocalizedString("Move to Enclosing Folder", comment: "Fileメニュー: 上の階層に移動"),
            action: #selector(MainWindowController.moveSelectionToEnclosingFolder(_:)),
            keyEquivalent: "u"
        )
        menu.addItem(.separator())
        addItem(
            NSLocalizedString("Move to Trash", comment: "Fileメニュー: ゴミ箱に入れる"),
            action: #selector(MainWindowController.moveSelectionToTrash(_:)), keyEquivalent: "\u{8}"
        )
        addItem(
            NSLocalizedString("Empty Trash", comment: "Fileメニュー: ゴミ箱を空にする"),
            action: #selector(MainWindowController.emptyTrash(_:)), keyEquivalent: "\u{8}", modifiers: [.command, .shift]
        )
        menu.addItem(.separator())
        addItem(
            NSLocalizedString("Eject", comment: "Fileメニュー: 取り出す"),
            action: #selector(MainWindowController.ejectVolume(_:)), keyEquivalent: "e"
        )
        menu.addItem(.separator())
        addItem(
            NSLocalizedString("Find", comment: "Fileメニュー: 検索"),
            action: #selector(MainWindowController.focusSearchField(_:)), keyEquivalent: "f"
        )
        menu.addItem(.separator())
        // NSWindow 自身が performClose(_:) を実装しているため、レスポンダ
        // チェーン経由で自動的に見つかる。
        addItem(
            NSLocalizedString("Close Window", comment: "Fileメニュー: ウィンドウを閉じる"),
            action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"
        )
        // ⌥を押している間だけ「すべてを閉じる」（⌘⌥W）に切り替わる代替項目
        let closeAllItem = NSMenuItem(
            title: NSLocalizedString("Close All", comment: "Fileメニュー: すべてを閉じる（⌥押下時）"),
            action: #selector(closeAllWindows(_:)), keyEquivalent: "w"
        )
        closeAllItem.keyEquivalentModifierMask = [.command, .option]
        closeAllItem.isAlternate = true
        closeAllItem.target = self
        menu.addItem(closeAllItem)
        return menu
    }

    /// "Arrange By" only affects Icon/Column view — List view sorts via
    /// its own clickable column headers, independently of this menu.
    private func makeViewMenu() -> NSMenu {
        let menu = NSMenu(title: NSLocalizedString("View", comment: "メニューバー: View"))
        // ⌘1〜⌘3 で表示切り替え。tag は ViewMode の rawValue（0=アイコン, 1=リスト, 2=カラム）
        let viewModes: [(String, String)] = [
            (NSLocalizedString("as Icons", comment: "Viewメニュー: アイコン表示"), "1"),
            (NSLocalizedString("as List", comment: "Viewメニュー: リスト表示"), "2"),
            (NSLocalizedString("as Columns", comment: "Viewメニュー: カラム表示"), "3"),
        ]
        for (index, (title, key)) in viewModes.enumerated() {
            let item = NSMenuItem(
                title: title, action: #selector(MainWindowController.setViewModeFromMenu(_:)), keyEquivalent: key
            )
            item.tag = index
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let arrangeMenu = NSMenu()
        for field in FileSortField.allCases {
            let item = NSMenuItem(
                title: field.displayName,
                action: #selector(MainWindowController.setSortField(_:)), keyEquivalent: ""
            )
            item.representedObject = field
            arrangeMenu.addItem(item)
        }
        let arrangeItem = NSMenuItem(
            title: NSLocalizedString("Arrange By", comment: "Viewメニュー: 整頓の基準サブメニュー"),
            action: nil, keyEquivalent: ""
        )
        arrangeItem.submenu = arrangeMenu
        menu.addItem(arrangeItem)
        return menu
    }

    private func makeGoMenu() -> NSMenu {
        let menu = NSMenu(title: NSLocalizedString("Go", comment: "メニューバー: Go"))
        menu.addItem(withTitle: NSLocalizedString("Back", comment: "Goメニュー: 戻る"),
                     action: #selector(MainWindowController.navigateBack(_:)), keyEquivalent: "[")
        menu.addItem(withTitle: NSLocalizedString("Forward", comment: "Goメニュー: 進む"),
                     action: #selector(MainWindowController.navigateForward(_:)), keyEquivalent: "]")
        let upArrow = String(UnicodeScalar(NSUpArrowFunctionKey)!)
        let item = NSMenuItem(
            title: NSLocalizedString("Enclosing Folder", comment: "Goメニュー: 上の階層のフォルダへ"),
            action: #selector(MainWindowController.goToEnclosingFolder(_:)),
            keyEquivalent: upArrow
        )
        item.keyEquivalentModifierMask = [.command]
        menu.addItem(item)
        menu.addItem(.separator())

        // Snow Leopard の移動メニューと同じ場所・同じキー
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let places: [(String, URL?, String, NSEvent.ModifierFlags)] = [
            (NSLocalizedString("Home", comment: "Goメニュー: ホーム"), home, "h", [.command, .shift]),
            (NSLocalizedString("Desktop", comment: "Goメニュー: デスクトップ"),
             fm.urls(for: .desktopDirectory, in: .userDomainMask).first, "d", [.command, .shift]),
            (NSLocalizedString("Documents", comment: "Goメニュー: 書類"),
             fm.urls(for: .documentDirectory, in: .userDomainMask).first, "o", [.command, .shift]),
            (NSLocalizedString("Downloads", comment: "Goメニュー: ダウンロード"),
             fm.urls(for: .downloadsDirectory, in: .userDomainMask).first, "l", [.command, .option]),
            (NSLocalizedString("Applications", comment: "Goメニュー: アプリケーション"),
             URL(fileURLWithPath: "/Applications"), "a", [.command, .shift]),
            (NSLocalizedString("Utilities", comment: "Goメニュー: ユーティリティ"),
             URL(fileURLWithPath: "/Applications/Utilities"), "u", [.command, .shift]),
        ]
        for (title, url, key, modifiers) in places {
            guard let url else { continue }
            let placeItem = NSMenuItem(
                title: title, action: #selector(MainWindowController.goToPlace(_:)), keyEquivalent: key
            )
            placeItem.keyEquivalentModifierMask = modifiers
            placeItem.representedObject = url
            menu.addItem(placeItem)
        }
        menu.addItem(.separator())
        let goToFolderItem = NSMenuItem(
            title: NSLocalizedString("Go to Folder…", comment: "Goメニュー: フォルダへ移動"),
            action: #selector(MainWindowController.goToFolder(_:)), keyEquivalent: "g"
        )
        goToFolderItem.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(goToFolderItem)
        let connectItem = NSMenuItem(
            title: NSLocalizedString("Connect to Server…", comment: "Goメニュー: サーバへ接続"),
            action: #selector(MainWindowController.connectToServer(_:)), keyEquivalent: "k"
        )
        menu.addItem(connectItem)
        return menu
    }

    private func makeEditMenu() -> NSMenu {
        // Standard Edit menu so text-field editing (rename, etc.) gets
        // working Cut/Copy/Paste/Undo/Redo via the normal responder chain
        // — without this, NSTextField editing sessions have no menu-driven
        // Cmd-Z/Cmd-C even though the key equivalents are handled by
        // AppKit automatically once the menu items exist.
        //
        // Copy/Paste の action セレクタは NSText.copy(_:)/paste(_:) と同名
        // ("copy:"/"paste:") を MainWindowController 側にも実装してあり、
        // テキスト編集中でなければファイルのコピー/貼り付けとしてそこまで
        // バブルアップする（MainWindowController.swift 参照）。
        let menu = NSMenu(title: NSLocalizedString("Edit", comment: "メニューバー: Edit"))
        menu.addItem(
            withTitle: NSLocalizedString("Undo", comment: "Editメニュー: 取り消す"),
            action: Selector(("undo:")), keyEquivalent: "z"
        )
        let redo = NSMenuItem(
            title: NSLocalizedString("Redo", comment: "Editメニュー: やり直す"),
            action: Selector(("redo:")), keyEquivalent: "z"
        )
        redo.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(redo)
        menu.addItem(.separator())
        menu.addItem(
            withTitle: NSLocalizedString("Cut", comment: "Editメニュー: カット"),
            action: #selector(NSText.cut(_:)), keyEquivalent: "x"
        )
        menu.addItem(
            withTitle: NSLocalizedString("Copy", comment: "Editメニュー: コピー"),
            action: #selector(NSText.copy(_:)), keyEquivalent: "c"
        )
        menu.addItem(
            withTitle: NSLocalizedString("Paste", comment: "Editメニュー: ペースト"),
            action: #selector(NSText.paste(_:)), keyEquivalent: "v"
        )
        menu.addItem(
            withTitle: NSLocalizedString("Select All", comment: "Editメニュー: すべてを選択"),
            action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"
        )
        return menu
    }
}
