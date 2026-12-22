import QtQuick
import QtQuick.Window
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import QtQuick.Dialogs
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.plasmoid
import org.kde.plasma.plasma5support as Plasma5Support
import org.kde.kirigami as Kirigami
import org.kde.private.desktopcontainment.folder as Folder

PlasmoidItem {
    id: root

    // The compact representation remains on the desktop; Plasma owns the
    // anchored fullRepresentation popup and its native open/close animation.
    property int unit: Kirigami.Units.gridUnit * 4
    property int iconSize: Math.max(16, Math.min(96, Math.round(Number(plasmoid.configuration.iconSize) || 32)))
    property int gridCellExtent: Math.max(unit, iconSize + (showLabels
        ? Math.ceil(itemLabelMetrics.height * 2 + Kirigami.Units.smallSpacing * 4)
        : Kirigami.Units.smallSpacing * 2))
    property int compactWidthCells: Math.max(1, Math.min(4, Math.round(Number(plasmoid.configuration.compactWidthCells) || 1)))
    property int compactHeightCells: Math.max(1, Math.min(4, Math.round(Number(plasmoid.configuration.compactHeightCells) || 1)))
    property int compactWidth: compactWidthCells * gridCellExtent
    property int compactHeight: compactHeightCells * gridCellExtent
    property int maxItems: Math.max(1, Math.min(500, Math.round(Number(plasmoid.configuration.maxItems) || 64)))

    // The expanded popup sizes itself to the visible grid. Keep at least two
    // cells horizontally so the header controls remain usable even when the
    // folder contains only one item. Larger folders use up to four columns;
    // empty/loading states keep a three-cell width.
    property int panelItemCount: Math.max(0, Math.min(folderCountModel.count, maxItems))
    property int gridColumns: panelItemCount > 0 ? Math.max(2, Math.min(4, panelItemCount)) : 3
    property int gridRows: panelItemCount > 0 ? Math.ceil(panelItemCount / gridColumns) : 2
    property int popupPadding: Kirigami.Units.smallSpacing
    property int popupSpacing: Kirigami.Units.smallSpacing
    property int popupHeaderHeight: Math.max(Kirigami.Units.iconSizes.medium, Kirigami.Units.gridUnit * 2)
    property int popupChromeHeight: popupHeaderHeight + popupSpacing + popupPadding * 2
    property int panelWidth: gridColumns * gridCellExtent + popupPadding * 2
    property int naturalPanelHeight: gridRows * gridCellExtent + popupChromeHeight
    property int maximumPanelHeight: Math.max(gridCellExtent + popupChromeHeight,
                                               Math.floor(Screen.height * 0.75))
    property int panelHeight: Math.min(naturalPanelHeight, maximumPanelHeight)
    property bool showLabels: plasmoid.configuration.showLabels !== false
    property bool showHidden: plasmoid.configuration.showHidden === true
    property bool showPreview: plasmoid.configuration.compactPreview === true
    property string baseFolderUrl: String(plasmoid.configuration.folderUrl || "")
    property string compactIconName: String(plasmoid.configuration.compactIcon || "folder").trim() || "folder"
    property string compactLabelOverride: String(plasmoid.configuration.compactLabel || "").trim()
    property string compactLabelText: compactLabelOverride.length > 0 ? compactLabelOverride : folderTitle(baseFolderUrl)
    property string currentFolderUrl: ""
    property var pathStack: []
    // Keep mouse/context-menu selection separate from keyboard index changes.
    property bool suppressGridSelectionSync: false
    property var desktopLaunchRequests: []
    property var desktopEntryNameCache: []
    property var desktopNameQueue: []
    property string activeDesktopNameCommand: ""
    property string activeDesktopNamePath: ""
    // The native FolderModel context menu emits requestRename; the Plasmoid
    // supplies the matching inline-style dialog and calls FolderModel.rename().
    property int renameTargetRow: -1
    property string renameInitialName: ""
    property int renameSelectionBoundary: -1
    property var renameTargetUrl: null
    // The rename editor lives inside fullRepresentation so it belongs to the
    // popup window, not the compact applet window. This avoids deactivation
    // races when KDE's native QMenu closes after choosing Rename.
    property var renameDialogObject: null
    property bool renameDialogOpen: false
    property bool renameRequestPending: false
    property bool renameOpenQueued: false
    signal openRenameDialogRequested()

    TextMetrics {
        id: itemLabelMetrics
        font: Kirigami.Theme.defaultFont
        text: "Ag"
    }

    QQC2.Action {
        id: chooseFolderAction
        text: i18n("Choose folder…")
        icon.name: "folder-open"
        onTriggered: folderPicker.open()
    }

    implicitWidth: compactWidth
    implicitHeight: compactHeight
    switchWidth: 100000
    switchHeight: 100000
    // Keep the fullRepresentation alive while its inline rename editor is open.
    hideOnWindowDeactivate: !renameDialogOpen

    Plasmoid.title: i18n("Folder Popup")
    Plasmoid.icon: root.compactIconName
    Plasmoid.backgroundHints: PlasmaCore.Types.NoBackground
    toolTipMainText: root.compactLabelText.length > 0
                     ? root.compactLabelText : root.folderTitle(root.baseFolderUrl)
    toolTipSubText: root.baseFolderUrl.length > 0
                    ? i18n("Open folder contents")
                    : i18n("Select a folder first")

    function folderTitle(url) {
        if (!url || String(url).length === 0) {
            return i18n("No folder selected")
        }
        var path = String(url).split(/[?#]/)[0]
        var parts = path.split("/")
        var lastPart = parts[parts.length - 1] || parts[parts.length - 2] || path
        try {
            return decodeURIComponent(lastPart)
        } catch (error) {
            return lastPart
        }
    }

    function normalizedLocation(urlValue) {
        var resolved = String(folderModel.resolve(String(urlValue || "")))
        var clean = resolved.split(/[?#]/)[0]
        var scheme = ""
        var authority = ""
        var path = clean

        var schemeEnd = clean.indexOf(":")
        if (schemeEnd > 0) {
            scheme = clean.substring(0, schemeEnd).toLowerCase()
            var remainder = clean.substring(schemeEnd + 1)

            if (remainder.indexOf("//") === 0) {
                var authorityAndPath = remainder.substring(2)
                var pathStart = authorityAndPath.indexOf("/")
                if (pathStart >= 0) {
                    authority = authorityAndPath.substring(0, pathStart).toLowerCase()
                    path = authorityAndPath.substring(pathStart)
                } else {
                    authority = authorityAndPath.toLowerCase()
                    path = "/"
                }
            } else {
                path = remainder || "/"
            }
        }

        try {
            path = decodeURIComponent(path)
        } catch (error) {
            // Keep the escaped path if it contains an invalid percent sequence.
        }

        while (path.length > 1 && path.endsWith("/")) {
            path = path.slice(0, -1)
        }

        return { scheme: scheme, authority: authority, path: path || "/" }
    }

    function isUrlInsideConfiguredFolder(urlValue) {
        if (baseFolderUrl.length === 0 || !urlValue) {
            return false
        }

        var rootLocation = normalizedLocation(baseFolderUrl)
        var candidateLocation = normalizedLocation(urlValue)
        if (rootLocation.scheme !== candidateLocation.scheme
            || rootLocation.authority !== candidateLocation.authority) {
            return false
        }

        if (candidateLocation.path === rootLocation.path) {
            return true
        }

        var prefix = rootLocation.path.endsWith("/")
                   ? rootLocation.path : rootLocation.path + "/"
        return candidateLocation.path.indexOf(prefix) === 0
    }

    function canGoBack() {
        if (pathStack.length === 0 || baseFolderUrl.length === 0) {
            return false
        }

        var previousUrl = pathStack[pathStack.length - 1]
        return isUrlInsideConfiguredFolder(folderModel.url)
               && isUrlInsideConfiguredFolder(previousUrl)
    }

    function enterFolder(row) {
        if (row < 0 || row >= panelItemCount) {
            return false
        }

        var previousUrl = String(folderModel.url)
        folderModel.cd(row)
        var nextUrl = String(folderModel.url)

        if (nextUrl.length === 0 || nextUrl === previousUrl) {
            return false
        }

        // Do not let a .desktop directory link escape the configured root.
        if (!isUrlInsideConfiguredFolder(nextUrl)) {
            folderModel.url = previousUrl
            return false
        }

        var nextStack = pathStack.slice(0)
        nextStack.push(previousUrl)
        pathStack = nextStack
        clearFileSelection()
        return true
    }

    function goBack() {
        if (!canGoBack()) {
            return
        }

        var nextStack = pathStack.slice(0)
        var previousUrl = nextStack.pop()
        if (!isUrlInsideConfiguredFolder(previousUrl)) {
            return
        }

        folderModel.url = previousUrl
        pathStack = nextStack
        clearFileSelection()
    }

    function openItem(row, isDirectory, fileUrl) {
        if (row < 0 || row >= panelItemCount) {
            return
        }

        if (isDirectory) {
            enterFolder(row)
            return
        }

        if (!launchDesktopEntry(fileUrl)) {
            // Keep KDE/KIO handling for regular files and non-local URLs.
            folderModel.run(row)
        }
    }

    function openCurrentFolder() {
        if (folderModel.url && String(folderModel.url).length > 0) {
            Qt.openUrlExternally(folderModel.url)
        }
    }

    function openBaseFolder() {
        if (baseFolderUrl.length > 0) {
            Qt.openUrlExternally(baseFolderUrl)
        }
    }

    function clearFileSelection() {
        if (fileGrid) {
            suppressGridSelectionSync = true
            fileGrid.currentIndex = -1
            suppressGridSelectionSync = false
        }
        folderModel.clearSelection()
    }

    function selectFile(row) {
        if (row < 0 || row >= panelItemCount) {
            return
        }

        folderModel.clearSelection()
        folderModel.setSelected(row)
        suppressGridSelectionSync = true
        fileGrid.currentIndex = row
        suppressGridSelectionSync = false
        fileGrid.forceActiveFocus()
    }

    function localPathForUrl(fileUrl) {
        if (!fileUrl) {
            return ""
        }
        try {
            if (typeof fileUrl.toLocalFile === "function") {
                return String(fileUrl.toLocalFile())
            }
        } catch (error) {
            // Fall through to the conservative file:// parser below.
        }
        var textUrl = String(fileUrl)
        if (textUrl.indexOf("file://") !== 0) {
            return ""
        }
        var encodedPath = textUrl.substring(7)
        try {
            return decodeURIComponent(encodedPath)
        } catch (error) {
            return encodedPath
        }
    }

    function shellQuote(value) {
        // DataEngine's executable source receives a shell command. Quote the
        // filename as one argument even if it contains spaces or apostrophes.
        return "'" + String(value).replace(/'/g, "'\\''") + "'"
    }

    function launchDesktopEntry(fileUrl) {
        var localPath = localPathForUrl(fileUrl)
        if (!localPath || localPath.charAt(0) !== "/" || !/\.desktop$/i.test(localPath)) {
            return false
        }

        // GIO launches the selected desktop entry directly, without KIO's
        // Open/Execute confirmation dialog.
        // The executable DataSource closes its capture pipes when this
        // command exits. Do not pass those short-lived descriptors to the GUI
        // application launched by GIO (Discord and Electron apps log to them).
        var command = "/usr/bin/gio launch " + shellQuote(localPath)
                     + " </dev/null >/dev/null 2>&1"
        for (var i = 0; i < desktopLaunchRequests.length; ++i) {
            if (desktopLaunchRequests[i].command === command) {
                return true
            }
        }

        var nextRequests = desktopLaunchRequests.slice(0)
        nextRequests.push({ command: command, url: fileUrl })
        desktopLaunchRequests = nextRequests
        desktopLauncher.connectSource(command)
        return true
    }

    function finishDesktopLaunchRequest(command, result) {
        var requestIndex = -1
        for (var i = 0; i < desktopLaunchRequests.length; ++i) {
            if (desktopLaunchRequests[i].command === command) {
                requestIndex = i
                break
            }
        }

        if (requestIndex < 0) {
            desktopLauncher.disconnectSource(command)
            return
        }

        var nextRequests = desktopLaunchRequests.slice(0)
        var request = nextRequests.splice(requestIndex, 1)[0]
        desktopLaunchRequests = nextRequests

        if (Number(result["exit code"]) !== 0) {
            console.warn("[FolderPopup] gio launch failed; falling back to KIO:", result.stderr || command)
            var row = folderModel.indexForUrl(request.url)
            if (row >= 0) {
                folderModel.run(row)
            }
        }

        desktopLauncher.disconnectSource(command)
    }

    function cachedDesktopEntryName(localPath) {
        for (var i = 0; i < desktopEntryNameCache.length; ++i) {
            if (desktopEntryNameCache[i].path === localPath) {
                return desktopEntryNameCache[i].name
            }
        }
        return ""
    }

    function hasCachedDesktopEntryName(localPath) {
        for (var i = 0; i < desktopEntryNameCache.length; ++i) {
            if (desktopEntryNameCache[i].path === localPath) {
                return true
            }
        }
        return false
    }

    function startNextDesktopNameRequest() {
        if (activeDesktopNameCommand.length > 0 || desktopNameQueue.length === 0) {
            return
        }

        var nextQueue = desktopNameQueue.slice(0)
        var request = nextQueue.shift()
        desktopNameQueue = nextQueue
        activeDesktopNameCommand = request.command
        activeDesktopNamePath = request.path
        desktopEntryReader.connectSource(request.command)
    }

    function requestDesktopEntryName(fileUrl) {
        var localPath = localPathForUrl(fileUrl)
        if (!localPath || localPath.charAt(0) !== "/" || !localPath.toLowerCase().endsWith(".desktop")) {
            return
        }

        if (hasCachedDesktopEntryName(localPath)
            || activeDesktopNamePath === localPath) {
            return
        }

        for (var i = 0; i < desktopNameQueue.length; ++i) {
            if (desktopNameQueue[i].path === localPath) {
                return
            }
        }

        // KConfig resolves Name[locale] consistently with KDE's .desktop handling.
        var command = "/usr/bin/kreadconfig6 --file " + shellQuote(localPath)
                   + " --group 'Desktop Entry' --key Name"
        var nextQueue = desktopNameQueue.slice(0)
        nextQueue.push({ command: command, path: localPath })
        desktopNameQueue = nextQueue
        startNextDesktopNameRequest()
    }

    function finishDesktopEntryNameRequest(command, result) {
        if (command !== activeDesktopNameCommand) {
            desktopEntryReader.disconnectSource(command)
            return
        }

        var localPath = activeDesktopNamePath
        var name = Number(result["exit code"]) === 0
                   ? String(result.stdout || "")
                         .replace(String.fromCharCode(13), "")
                         .replace(String.fromCharCode(10), "")
                   : ""
        var nextCache = []
        for (var i = 0; i < desktopEntryNameCache.length; ++i) {
            if (desktopEntryNameCache[i].path !== localPath) {
                nextCache.push(desktopEntryNameCache[i])
            }
        }
        nextCache.push({ path: localPath, name: name })
        desktopEntryNameCache = nextCache

        activeDesktopNameCommand = ""
        activeDesktopNamePath = ""
        desktopEntryReader.disconnectSource(command)
        Qt.callLater(function() {
            root.startNextDesktopNameRequest()
        })
    }

    function itemDisplayName(fileUrl, fallbackName) {
        var localPath = localPathForUrl(fileUrl)
        if (localPath.length > 0 && localPath.toLowerCase().endsWith(".desktop")) {
            var name = cachedDesktopEntryName(localPath)
            return name.length > 0 ? name : fallbackName
        }
        return fallbackName
    }

    function physicalNameForUrl(fileUrl, fallbackName) {
        var localPath = localPathForUrl(fileUrl)
        if (localPath.length > 0) {
            var slash = localPath.lastIndexOf("/")
            return slash >= 0 ? localPath.substring(slash + 1) : localPath
        }
        return String(fallbackName || "")
    }

    function scheduleRename() {
        // The native QMenu is a separate transient window. Defer creation/opening
        // until its triggered/aboutToHide sequence has completed, while keeping
        // the Plasmoid popup alive during the hand-off.
        if (renameRequestPending) {
            return
        }
        renameRequestPending = true
        renameDialogOpen = true
        Qt.callLater(function() {
            renameRequestPending = false
            root.beginRename()
        })
    }

    function beginRename() {
        if ((renameDialogObject && renameDialogObject.visible) || renameOpenQueued) {
            return
        }

        var row = renameTargetRow
        if (row < 0 || row >= folderCountModel.count) {
            row = -1
            for (var i = 0; i < folderCountModel.count; ++i) {
                if (folderModel.isSelected(i)) {
                    row = i
                    break
                }
            }
        }
        if (row < 0 || row >= folderCountModel.count) {
            console.warn("[FolderPopup] Rename requested, but no valid selected row was found")
            renameDialogOpen = false
            return
        }

        // The right-click handler stores the corresponding URL as an additional
        // guard and as the source for the initial filename. FolderModel owns the
        // actual rename operation and validates the row before applying it.
        var targetUrl = renameTargetUrl
        if (!targetUrl) {
            console.warn("[FolderPopup] Rename requested without a stored target URL")
            renameDialogOpen = false
            return
        }
        renameInitialName = physicalNameForUrl(targetUrl, "")
        if (renameInitialName.length === 0) {
            console.warn("[FolderPopup] Rename requested, but the selected item's name is empty")
            renameDialogOpen = false
            return
        }

        renameTargetRow = row
        renameTargetUrl = targetUrl
        renameSelectionBoundary = folderModel.fileExtensionBoundary(row)

        renameDialogOpen = true
        console.info("[FolderPopup] Rename request prepared for row", row, "name", renameInitialName)
        openRenameDialogRequested()
    }


    onBaseFolderUrlChanged: {
        pathStack = []
        renameTargetRow = -1
        renameTargetUrl = null
        currentFolderUrl = baseFolderUrl
        if (folderModel.url !== baseFolderUrl) {
            folderModel.url = baseFolderUrl
        }
    }

    Component.onCompleted: {
        currentFolderUrl = baseFolderUrl
        if (baseFolderUrl.length > 0) {
            folderModel.url = baseFolderUrl
        }
    }

    Folder.FolderModel {
        id: folderModel
        applet: Plasmoid
        sortMode: {
            // FolderModel sorts by KDirModel's columns: name=0, size=1,
            // modified=2, type=6. These are the same semantics as Dolphin.
            switch (String(plasmoid.configuration.sortField || "name")) {
            case "type": return 6
            case "time": return 2
            case "size": return 1
            default: return 0
            }
        }
        sortDesc: plasmoid.configuration.sortReversed === true
        sortDirsFirst: true
        showHiddenFiles: root.showHidden
        // Parse .desktop files in any selected folder, not only desktop:/.
        // This makes launcher and internet-link Icon= entries available.
        parseDesktopFiles: true
        previews: false
        onUrlChanged: {
            root.clearFileSelection()
            root.currentFolderUrl = url
        }
        // FolderModel's native Rename QAction emits requestRename. Listen to
        // both the model signal and QAction::triggered: the guard in
        // scheduleRename() collapses them into one deferred dialog opening.
        onRequestRename: root.scheduleRename()
    }

    Connections {
        target: folderModel.action("rename")
        function onTriggered() {
            root.scheduleRename()
        }
    }

    // Read Name from local .desktop launchers. Fallback to FolderModel's display
    // role while the query is pending or when the key is unavailable.
    Plasma5Support.DataSource {
        id: desktopEntryReader
        engine: "executable"
        connectedSources: []
        onNewData: function(sourceName, data) {
            root.finishDesktopEntryNameRequest(sourceName, data)
        }
    }

    // Launch local .desktop entries without KIO's confirmation menu.
    Plasma5Support.DataSource {
        id: desktopLauncher
        engine: "executable"
        connectedSources: []
        onNewData: function(sourceName, data) {
            root.finishDesktopLaunchRequest(sourceName, data)
        }
    }

    FolderDialog {
        id: folderPicker
        title: i18n("Select a folder")
        onAccepted: plasmoid.configuration.folderUrl = selectedFolder.toString()
    }

    Plasmoid.contextualActions: [
        PlasmaCore.Action {
            text: i18n("Choose folder…")
            icon.name: "folder-open"
            onTriggered: folderPicker.open()
        },
        PlasmaCore.Action {
            text: i18n("Refresh contents")
            icon.name: "view-refresh"
            enabled: root.baseFolderUrl.length > 0
            onTriggered: folderModel.refresh()
        },
        PlasmaCore.Action {
            text: i18n("Open the selected folder in the file manager")
            icon.name: "system-file-manager"
            enabled: root.baseFolderUrl.length > 0
            onTriggered: root.openBaseFolder()
        }
    ]

    // The FolderModel itself is passed to the views. This is the same
    // model/delegate arrangement used by Plasma's FolderView and avoids an
    // extra filtered DelegateModel layer that could report rows without
    // displaying delegates. A tiny adapter exposes the live row count.
    DelegateModel {
        id: folderCountModel
        model: folderModel
        delegate: Item { }
    }

    compactRepresentation: Item {
        id: compactView
        implicitWidth: root.compactWidth
        implicitHeight: root.compactHeight
        Layout.minimumWidth: implicitWidth
        Layout.minimumHeight: implicitHeight
        Layout.preferredWidth: implicitWidth
        Layout.preferredHeight: implicitHeight

        // A hover-only visual highlight. HoverHandler observes the pointer
        // without grabbing it, changing the applet geometry, or starting a drag.
        HoverHandler {
            id: compactHover
        }

        Rectangle {
            anchors.fill: parent
            anchors.margins: 1
            radius: Kirigami.Units.mediumSpacing
            color: Kirigami.Theme.highlightColor
            opacity: compactHover.hovered ? 0.13 : 0.0
            border.color: Kirigami.Theme.highlightColor
            border.width: compactHover.hovered ? 1 : 0
            Behavior on opacity {
                NumberAnimation {
                    duration: Kirigami.Units.shortDuration
                    easing.type: Easing.OutCubic
                }
            }
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: Kirigami.Units.smallSpacing
            spacing: Kirigami.Units.smallSpacing / 2

            Item {
                id: folderIconArea
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.minimumHeight: 0

                // Keep the folder glyph visible as the background. The first
                // four children are drawn as a small icon mosaic inside it.
                Kirigami.Icon {
                    id: mainFolderIcon
                    anchors.centerIn: parent
                    width: Math.min(parent.width, parent.height) * 0.86
                    height: width
                    source: root.compactIconName
                    fallback: "folder"
                    Accessible.ignored: true
                }

                GridView {
                    id: compactContentsGrid
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: parent.height * 0.17
                    width: Math.min(parent.width, parent.height) * 0.48
                    height: width
                    cellWidth: width / 2
                    cellHeight: height / 2
                    flow: GridView.FlowLeftToRight
                    model: visible ? folderModel : null
                    interactive: false
                    clip: true
                    cacheBuffer: 0
                    boundsBehavior: Flickable.StopAtBounds
                    visible: root.showPreview
                            && folderModel.status === Folder.FolderModel.Ready
                            && folderCountModel.count > 0

                    delegate: Item {
                        required property int index
                        required property var decoration
                        required property var url
                        width: compactContentsGrid.cellWidth
                        height: compactContentsGrid.cellHeight
                        Rectangle {
                            anchors.fill: parent
                            anchors.margins: Kirigami.Units.smallSpacing / 4
                            radius: Kirigami.Units.smallSpacing / 3
                            color: Kirigami.Theme.backgroundColor
                            opacity: 0.96
                            border.width: 1
                            border.color: Kirigami.Theme.disabledTextColor
                            Accessible.ignored: true
                        }

                        Kirigami.Icon {
                            anchors.fill: parent
                            anchors.margins: Math.max(1, Kirigami.Units.smallSpacing / 3)
                            source: decoration
                            fallback: "unknown"
                            Accessible.ignored: true
                        }

                        Accessible.ignored: true
                    }

                    Accessible.ignored: true
                }
            }

            QQC2.Label {
                id: compactTitle
                Layout.fillWidth: true
                Layout.maximumHeight: implicitHeight
                visible: root.compactLabelText.length > 0
                text: root.compactLabelText
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
                font: Kirigami.Theme.smallFont
            }
        }

        // Only a tap opens the folder. FolderPopup contains no custom
        // applet-drag handler; desktop placement remains a Plasma-shell feature.
        TapHandler {
            acceptedButtons: Qt.LeftButton
            gesturePolicy: TapHandler.WithinBounds
            onTapped: root.expanded = !root.expanded
        }

        Accessible.role: Accessible.Button
        Accessible.name: root.compactLabelText.length > 0
                         ? i18n("%1. Open folder contents", root.compactLabelText)
                         : i18n("Open folder contents")
    }

    fullRepresentation: Item {
        id: popupView
        implicitWidth: root.panelWidth
        implicitHeight: root.panelHeight
        // Keep the popup constrained to the calculated content size.
        // Plasma persists popupWidth/popupHeight after closing a popup. If
        // only preferred/implicit sizes are supplied, those saved dimensions
        // can override future automatic sizing. Matching min/max constraints
        // make the content-driven size authoritative; Plasma's popup host
        // then resizes the window whenever these hints change.
        Layout.minimumWidth: root.panelWidth
        Layout.maximumWidth: root.panelWidth
        Layout.minimumHeight: root.panelHeight
        Layout.maximumHeight: root.panelHeight
        Layout.preferredWidth: root.panelWidth
        Layout.preferredHeight: root.panelHeight

        MouseArea {
            anchors.fill: parent
            z: -1
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onPressed: mouse => {
                root.clearFileSelection()
                if (mouse.button === Qt.RightButton) {
                    folderModel.openContextMenu(popupView, mouse.modifiers)
                }
                mouse.accepted = true
            }
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: Kirigami.Units.smallSpacing
            spacing: Kirigami.Units.smallSpacing

            RowLayout {
                Layout.fillWidth: true
                Layout.minimumHeight: Kirigami.Units.iconSizes.medium
                spacing: Kirigami.Units.smallSpacing

                QQC2.ToolButton {
                    icon.name: "go-previous"
                    enabled: root.canGoBack()
                    display: QQC2.AbstractButton.IconOnly
                    padding: 0
                    Layout.minimumWidth: Kirigami.Units.iconSizes.medium
                    text: i18n("Back")
                    QQC2.ToolTip.visible: hovered
                    QQC2.ToolTip.text: i18n("Back")
                    onClicked: root.goBack()
                }

                QQC2.Label {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: root.folderTitle(root.currentFolderUrl)
                    elide: Text.ElideMiddle
                    font.bold: true
                }

                QQC2.ToolButton {
                    icon.name: "view-refresh"
                    display: QQC2.AbstractButton.IconOnly
                    padding: 0
                    Layout.minimumWidth: Kirigami.Units.iconSizes.medium
                    text: i18n("Refresh contents")
                    QQC2.ToolTip.visible: hovered
                    QQC2.ToolTip.text: i18n("Refresh contents")
                    enabled: root.currentFolderUrl.length > 0
                             && folderModel.status !== Folder.FolderModel.Listing
                    onClicked: folderModel.refresh()
                }

                QQC2.ToolButton {
                    icon.name: "system-file-manager"
                    display: QQC2.AbstractButton.IconOnly
                    padding: 0
                    Layout.minimumWidth: Kirigami.Units.iconSizes.medium
                    text: i18n("Open in file manager")
                    QQC2.ToolTip.visible: hovered
                    QQC2.ToolTip.text: i18n("Open in file manager")
                    enabled: root.currentFolderUrl.length > 0
                    onClicked: root.openCurrentFolder()
                }
            }

            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true
                visible: folderModel.status !== Folder.FolderModel.Ready || folderCountModel.count === 0

                Kirigami.PlaceholderMessage {
                    anchors.centerIn: parent
                    width: Math.max(0, parent.width - Kirigami.Units.largeSpacing * 2)
                    icon.name: {
                        if (root.baseFolderUrl.length === 0) {
                            return "folder-open"
                        }
                        if (folderModel.status === Folder.FolderModel.Listing) {
                            return "view-refresh"
                        }
                        if (folderModel.errorString && folderModel.errorString.length > 0) {
                            return "dialog-error"
                        }
                        return "folder"
                    }
                    icon.width: root.baseFolderUrl.length === 0
                                ? Kirigami.Units.iconSizes.large
                                : Kirigami.Units.iconSizes.huge
                    icon.height: icon.width
                    text: {
                        if (root.baseFolderUrl.length === 0) {
                            return i18n("Select a folder")
                        }
                        if (folderModel.status === Folder.FolderModel.Listing) {
                            return i18n("Loading folder contents…")
                        }
                        if (folderModel.errorString && folderModel.errorString.length > 0) {
                            return i18n("Could not open the folder")
                        }
                        if (folderModel.status === Folder.FolderModel.Ready && folderCountModel.count === 0) {
                            return i18n("Folder is empty")
                        }
                        return i18n("Folder is unavailable")
                    }
                    explanation: {
                        if (root.baseFolderUrl.length === 0) {
                            return i18n("Choose a local folder in Settings or use the button below.")
                        }
                        if (folderModel.status === Folder.FolderModel.Listing) {
                            return i18n("The folder contents are loading.")
                        }
                        if (folderModel.errorString && folderModel.errorString.length > 0) {
                            return folderModel.errorString
                        }
                        if (folderModel.status === Folder.FolderModel.Ready && folderCountModel.count === 0) {
                            return i18n("Add files or open the context menu to create a new item.")
                        }
                        return i18n("Check the folder path and access permissions.")
                    }
                    helpfulAction: root.baseFolderUrl.length === 0 ? chooseFolderAction : null
                }
            }

            GridView {
                id: fileGrid
                Layout.fillWidth: true
                Layout.fillHeight: true
                visible: folderModel.status === Folder.FolderModel.Ready && folderCountModel.count > 0
                clip: true
                Layout.minimumHeight: root.gridCellExtent
                cellWidth: root.gridCellExtent
                cellHeight: root.gridCellExtent
                model: folderModel
                cacheBuffer: 0
                activeFocusOnTab: true
                keyNavigationEnabled: true
                currentIndex: -1
                onCurrentIndexChanged: {
                    if (root.suppressGridSelectionSync) {
                        return
                    }
                    // Do not let keyboard navigation move onto rows hidden by maxItems.
                    if (currentIndex >= root.panelItemCount && root.panelItemCount > 0) {
                        root.suppressGridSelectionSync = true
                        currentIndex = root.panelItemCount - 1
                        root.suppressGridSelectionSync = false
                        return
                    }
                    if (currentIndex >= 0) {
                        folderModel.clearSelection()
                        folderModel.setSelected(currentIndex)
                    }
                }
                Keys.onEscapePressed: event => {
                    root.clearFileSelection()
                    event.accepted = true
                }
                // TapHandler also observes clicks in empty cells without taking
                // over clicks handled by the file delegate's MouseArea.
                TapHandler {
                    acceptedButtons: Qt.LeftButton
                    onTapped: eventPoint => {
                        var contentPoint = fileGrid.mapToItem(fileGrid.contentItem,
                                                               eventPoint.position.x,
                                                               eventPoint.position.y)
                        var row = fileGrid.indexAt(contentPoint.x, contentPoint.y)
                        if (row < 0) {
                            root.clearFileSelection()
                            fileGrid.forceActiveFocus()
                        }
                    }
                }
                highlight: Rectangle {
                    radius: Kirigami.Units.smallSpacing
                    color: Kirigami.Theme.highlightColor
                    opacity: 0.10
                    Accessible.ignored: true
                }
                highlightMoveDuration: Kirigami.Units.shortDuration
                delegate: Item {
                    id: fileDelegate
                    width: fileGrid.cellWidth
                    height: fileGrid.cellHeight
                    required property int index
                    required property var decoration
                    required property bool isDir
                    required property string display
                    required property string displayWrapped
                    required property string type
                    required property var url
                    property string itemLabel: root.itemDisplayName(url, display)
                    visible: index < root.maxItems
                    focus: GridView.isCurrentItem
                    Component.onCompleted: root.requestDesktopEntryName(url)

                    Connections {
                        target: folderModel
                        function onDataChanged(topLeft, bottomRight, roles) {
                            if (topLeft && bottomRight
                                && fileDelegate.index >= topLeft.row
                                && fileDelegate.index <= bottomRight.row) {
                                // No forced refresh: selection/data updates must not
                                // discard a previously resolved Desktop Entry Name.
                                root.requestDesktopEntryName(fileDelegate.url)
                            }
                        }
                    }

                    Keys.onReturnPressed: event => {
                        root.openItem(fileDelegate.index, fileDelegate.isDir, fileDelegate.url)
                        event.accepted = true
                    }
                    Keys.onEnterPressed: event => {
                        root.openItem(fileDelegate.index, fileDelegate.isDir, fileDelegate.url)
                        event.accepted = true
                    }
                    Keys.onSpacePressed: event => {
                        root.openItem(fileDelegate.index, fileDelegate.isDir, fileDelegate.url)
                        event.accepted = true
                    }
                    Keys.onEscapePressed: event => {
                        root.clearFileSelection()
                        event.accepted = true
                    }

                    Rectangle {
                        anchors.fill: parent
                        anchors.margins: Kirigami.Units.smallSpacing / 2
                        radius: Kirigami.Units.smallSpacing
                        color: Kirigami.Theme.highlightColor
                        opacity: itemMouse.containsMouse ? 0.16 : 0
                    }

                    Column {
                        anchors.fill: parent
                        anchors.margins: Kirigami.Units.smallSpacing
                        spacing: Kirigami.Units.smallSpacing / 2

                        Kirigami.Icon {
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: Math.min(root.iconSize, parent.width - 2)
                            height: width
                            source: fileDelegate.decoration
                            fallback: fileDelegate.isDir ? "folder" : "unknown"
                            Accessible.ignored: true
                        }

                        Text {
                            width: parent.width
                            visible: root.showLabels
                            text: fileDelegate.itemLabel
                            color: Kirigami.Theme.textColor
                            font: Kirigami.Theme.defaultFont
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignTop
                            wrapMode: Text.Wrap
                            maximumLineCount: 2
                            elide: Text.ElideRight
                            Accessible.ignored: true
                        }
                    }

                    // TapHandler keeps left-click gestures separate from the
                    // right-click context menu and from GridView's selection model.
                    TapHandler {
                        acceptedButtons: Qt.LeftButton
                        onSingleTapped: (eventPoint, button) => {
                            if (button === Qt.LeftButton) {
                                root.selectFile(fileDelegate.index)
                            }
                        }
                        onDoubleTapped: (eventPoint, button) => {
                            if (button === Qt.LeftButton) {
                                root.openItem(fileDelegate.index, fileDelegate.isDir, fileDelegate.url)
                            }
                        }
                    }

                    MouseArea {
                        id: itemMouse
                        anchors.fill: parent
                        acceptedButtons: Qt.RightButton
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        QQC2.ToolTip.visible: containsMouse
                        QQC2.ToolTip.text: fileDelegate.itemLabel

                        // Use FolderModel's native KDE/KIO file context menu.
                        // Preserve an existing multi-selection when right-clicking
                        // an item that is already selected.
                        onPressed: mouse => {
                            if (mouse.button === Qt.RightButton) {
                                if (!folderModel.isSelected(fileDelegate.index)) {
                                    folderModel.clearSelection()
                                    folderModel.setSelected(fileDelegate.index)
                                }
                                root.suppressGridSelectionSync = true
                                fileGrid.currentIndex = fileDelegate.index
                                root.suppressGridSelectionSync = false
                                root.renameTargetRow = fileDelegate.index
                                root.renameTargetUrl = fileDelegate.url
                                root.renameInitialName = root.physicalNameForUrl(fileDelegate.url, fileDelegate.display)
                                folderModel.openContextMenu(fileDelegate, mouse.modifiers)
                                mouse.accepted = true
                            }
                        }
                    }

                    Accessible.role: Accessible.Button
                    Accessible.name: fileDelegate.itemLabel
                    Accessible.description: fileDelegate.isDir
                                            ? i18n("Open folder")
                                            : i18n("Open file")
                }
                boundsBehavior: Flickable.StopAtBounds
                QQC2.ScrollBar.vertical: QQC2.ScrollBar { }
            }

        }

        Connections {
            target: root
            function onOpenRenameDialogRequested() {
                // The native QMenu is a transient child of this popup window.
                // Create and open the Dialog only after the QAction signal has
                // unwound and the QMenu has had a chance to close.
                if (!root.renameDialogObject) {
                    root.renameDialogObject = renameDialogComponent.createObject(popupView)
                }
                if (!root.renameDialogObject) {
                    console.warn("[FolderPopup] Could not create the rename dialog")
                    root.renameDialogOpen = false
                    return
                }
                root.renameOpenQueued = true
                console.info("[FolderPopup] Opening rename dialog")
                Qt.callLater(function() {
                    root.renameOpenQueued = false
                    if (root.renameDialogObject && !root.renameDialogObject.visible) {
                        root.renameDialogObject.open()
                    }
                })
            }
        }

        // Created on demand in the expanded popup's own QQuickWindow.
        Component {
            id: renameDialogComponent

            QQC2.Dialog {
                id: renameDialog
                parent: popupView
                x: Math.max(0, Math.round((popupView.width - width) / 2))
                y: Math.max(0, Math.round((popupView.height - height) / 2))
                width: Math.min(popupView.width - 2 * Kirigami.Units.largeSpacing,
                                Kirigami.Units.gridUnit * 24)
                modal: true
                focus: true
                title: i18n("Rename")
                standardButtons: QQC2.Dialog.Ok | QQC2.Dialog.Cancel
                Component.onDestruction: {
                    if (root.renameDialogObject === renameDialog) {
                        root.renameDialogObject = null
                    }
                    root.renameOpenQueued = false
                }
                onOpened: {
                    root.renameDialogOpen = true
                    renameField.text = root.renameInitialName
                    renameField.forceActiveFocus()
                    renameField.select(0, Math.max(0, root.renameSelectionBoundary))
                }
                onClosed: {
                    root.renameDialogOpen = false
                    root.renameOpenQueued = false
                }
                onAccepted: {
                    // Keep the exact text: leading and trailing spaces are valid
                    // filename characters on Linux. Only an all-whitespace name
                    // is rejected here.
                    var newName = renameField.text
                    if (root.renameTargetRow >= 0 && newName.trim().length > 0) {
                        console.info("[FolderPopup] Renaming row", root.renameTargetRow, "to", newName)
                        folderModel.rename(root.renameTargetRow, newName)
                    }
                    root.renameTargetRow = -1
                    root.renameTargetUrl = null
                }
                onRejected: {
                    root.renameTargetRow = -1
                    root.renameTargetUrl = null
                }
                contentItem: ColumnLayout {
                    spacing: Kirigami.Units.smallSpacing
                    QQC2.Label {
                        Layout.fillWidth: true
                        text: i18n("New file or folder name:")
                        wrapMode: Text.WordWrap
                    }
                    QQC2.TextField {
                        id: renameField
                        Layout.fillWidth: true
                        text: root.renameInitialName
                        selectByMouse: true
                        onAccepted: renameDialog.accept()
                    }
                }
            }
        }
    }
}
