// Print whether each app the launcher lists has an icon it can draw, then quit.
import QtQuick
import Quickshell

Scope {
    // Reading the list starts the scan, which fills it in later.
    readonly property var apps: DesktopEntries.applications.values
    Timer {
        interval: 3000
        running: true
        onTriggered: {
            for (const app of apps)
                if (!app.noDisplay && app.icon)
                    console.info("ICON " + (Quickshell.iconPath(app.icon, true) ? "ok " : "missing ") + app.name + " (" + app.icon + ")");
            Qt.quit();
        }
    }
}
