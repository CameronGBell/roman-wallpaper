// Counts the fullscreen windows (games, video) on this wallpaper's screen.
// Loaded through a Loader so the wallpaper still works where the task manager isn't available
// (the lock screen).
import QtQuick
import org.kde.taskmanager as TaskManager

Item {
    id: fb
    property rect screenRect          // this wallpaper's monitor, set by main.qml
    property int fullscreenHere: 0

    TaskManager.VirtualDesktopInfo { id: vdi }
    TaskManager.ActivityInfo { id: ai }
    TaskManager.TasksModel {
        id: tasks
        groupMode: TaskManager.TasksModel.GroupDisabled
        screenGeometry: fb.screenRect
        virtualDesktop: vdi.currentDesktop
        activity: ai.currentActivity
        filterByScreen: true
        filterByVirtualDesktop: true
        filterByActivity: true
        filterMinimized: true
    }
    // Recount from scratch on every change (an incremental counter drifted).
    function recount() {
        let f = 0;
        for (let i = 0; i < taskRepeater.count; i++) {
            const it = taskRepeater.itemAt(i);
            if (it && it.isFullScreen) f++;
        }
        fullscreenHere = f;
    }
    Repeater {
        id: taskRepeater
        model: tasks
        onItemAdded: Qt.callLater(fb.recount)
        onItemRemoved: Qt.callLater(fb.recount)
        delegate: Item {
            required property var model
            readonly property bool isFullScreen: model.IsFullScreen === true
            onIsFullScreenChanged: Qt.callLater(fb.recount)
        }
    }
}
