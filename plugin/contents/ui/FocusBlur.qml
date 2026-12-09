// Counts the focused (active) windows on this wallpaper's screen, for the focused-window blur.
// Loaded through a Loader so the wallpaper still works where the task manager isn't available
// (the lock screen).
import QtQuick
import QtQuick.Window
import org.kde.taskmanager as TaskManager

Item {
    id: fb
    property int activeHere: 0
    property int fullscreenHere: 0     // fullscreen windows (games, video) on this screen

    TaskManager.VirtualDesktopInfo { id: vdi }
    TaskManager.ActivityInfo { id: ai }
    TaskManager.TasksModel {
        id: tasks
        groupMode: TaskManager.TasksModel.GroupDisabled
        screenGeometry: Qt.rect(Screen.virtualX, Screen.virtualY, Screen.width, Screen.height)
        virtualDesktop: vdi.currentDesktop
        activity: ai.currentActivity
        filterByScreen: true
        filterByVirtualDesktop: true
        filterByActivity: true
        filterMinimized: true
    }
    // Recount from scratch on every change (an incremental counter drifted and got stuck blurred).
    function recountActive() {
        let n = 0, f = 0;
        for (let i = 0; i < taskRepeater.count; i++) {
            const it = taskRepeater.itemAt(i);
            if (it && it.isActive) n++;
            if (it && it.isFullScreen) f++;
        }
        activeHere = n;
        fullscreenHere = f;
    }
    Repeater {
        id: taskRepeater
        model: tasks
        onItemAdded: Qt.callLater(fb.recountActive)
        onItemRemoved: Qt.callLater(fb.recountActive)
        delegate: Item {
            required property var model
            readonly property bool isActive: model.IsActive === true
            readonly property bool isFullScreen: model.IsFullScreen === true
            onIsActiveChanged: Qt.callLater(fb.recountActive)
            onIsFullScreenChanged: Qt.callLater(fb.recountActive)
        }
    }
}
