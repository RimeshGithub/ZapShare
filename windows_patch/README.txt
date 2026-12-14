Windows Wi-Fi Direct plugin (C++/WinRT) - 4 small edits in the generated windows/ folder.

1. Copy wifi_direct_channel.h and wifi_direct_channel.cpp to  windows/runner/

2. windows/runner/CMakeLists.txt - add the source to add_executable(...) :
       "wifi_direct_channel.cpp"
   and, after the existing target_link_libraries line, add:
       target_link_libraries(${BINARY_NAME} PRIVATE "windowsapp")

3. windows/runner/flutter_window.cpp
       #include "wifi_direct_channel.h"
   and inside FlutterWindow::OnCreate(), right after RegisterPlugins(flutter_controller_->engine()):
       RegisterWifiDirectChannel(flutter_controller_->engine()->messenger());
   and inside FlutterWindow::OnDestroy():
       ShutdownWifiDirectChannel();

4. Needs the Windows 10 SDK 10.0.17763 or newer (Visual Studio "Desktop development with C++").

Requirements on the PC: a Wi-Fi adapter whose driver supports Wi-Fi Direct (most Intel/Qualcomm/Realtek
adapters from the last years do) and Wi-Fi turned ON. If Wi-Fi Direct is unavailable the app tells the user and
falls back to the Windows Mobile Hotspot.


---------------------------------------------------------------------------------------------------
Video / music thumbnails on Windows (media_thumb_channel.cpp / .h) - same 3 steps as above:

1. Copy media_thumb_channel.h and media_thumb_channel.cpp to  windows/runner/
2. windows/runner/CMakeLists.txt - add  "media_thumb_channel.cpp"  to add_executable(...)
   (the needed system libraries are linked from the .cpp itself; nothing else to add)
3. windows/runner/flutter_window.cpp
       #include "media_thumb_channel.h"
   in OnCreate(), next to RegisterWifiDirectChannel(...):
       RegisterMediaThumbChannel(flutter_controller_->engine()->messenger());
   in OnDestroy(), next to ShutdownWifiDirectChannel():
       ShutdownMediaThumbChannel();

Uses the same thumbnails File Explorer shows: videos need a codec/thumbnail handler Windows knows (mp4/H.264,
mov, avi, wmv work out of the box; mkv/webm need the free "Web Media Extensions"/"VP9" Store extensions or a
codec pack), music shows its embedded album art. Anything Explorer shows only a generic icon for keeps the
app's icon too. Do a full rebuild (flutter run -d windows) after adding the native files.

App icons: .exe files in the lists show the program's own icon (same plugin, ICONONLY mode). Nothing extra to set up.
