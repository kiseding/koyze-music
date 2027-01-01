#include "my_application.h"

int main(int argc, char** argv) {
  // Desktop actions target the existing MPRIS owner, never launch a second player.
  if (argc == 3 && g_str_equal(argv[1], "--media-action")) {
    if (!g_str_equal(argv[2], "Previous") && !g_str_equal(argv[2], "PlayPause") &&
        !g_str_equal(argv[2], "Next")) return 1;
    g_autoptr(GDBusConnection) bus = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, nullptr);
    if (!bus) return 1;
    g_autoptr(GVariant) result = g_dbus_connection_call_sync(
        bus, "org.mpris.MediaPlayer2.koyze", "/org/mpris/MediaPlayer2",
        "org.mpris.MediaPlayer2.Player", argv[2], nullptr, nullptr,
        G_DBUS_CALL_FLAGS_NO_AUTO_START, 2000, nullptr, nullptr);
    return result ? 0 : 1;
  }
  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
