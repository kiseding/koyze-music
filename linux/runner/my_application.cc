#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#include <unistd.h>

#include "desktop_media.h"
#include "desktop_lyric_window.h"
#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  // MPRIS 媒体面板集成。Dart 侧通过 koyze/desktop_media 通道驱动它。
  DesktopMedia* desktop_media;
  DesktopLyricWindow* desktop_lyric_window;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// 首页内容高度以 test/home_content_height_test.dart 为准；底部 Dock 和悬浮播放器
// 预留约 160px，低于这个高度首页就要滚动，
// 所以它是默认窗口高度的硬下限。（实测方式见 test/home_content_height_test.dart。）
constexpr int kHomeContentHeight = 977;
// 在内容下限之上再留出的呼吸余量。
constexpr int kBreathingRoom = 76;
// 桌面端默认高度 = 首页内容下限 + 呼吸余量。按「刚好装下首页且不局促」定，
// 而不是按屏幕高度的百分比——百分比在高分辨率屏上会开出一个几乎顶满整屏的窗口。
constexpr int kComfortableContentHeight = kHomeContentHeight + kBreathingRoom;
// 但小屏上不能顶满：最多占工作区高度的这个比例，其余留给桌面。
constexpr double kMaxWorkAreaFraction = 0.85;
// 屏幕实在放不下时的保底高度；再矮就交给首页自身滚动。
constexpr int kMinContentHeight = 560;
// 窗口可拖拽缩小的最小内容尺寸（逻辑单位），防止侧栏、歌单表与底栏被压坏。
constexpr int kMinWindowWidth = 900;
constexpr int kMinWindowHeight = 600;
// 上下留出的空隙，避免窗口贴死工作区边缘。
constexpr int kVerticalClearance = 80;
// PC 端默认窗口使用 4:3 横屏比例。
constexpr double kLandscapeWidthPerHeight = 4.0 / 3.0;

// 宽度取 4:3 比例，但不低于最小窗口宽度。
static int landscape_width_for(int height, int min_width) {
  const int scaled_width = static_cast<int>(height * kLandscapeWidthPerHeight);
  return scaled_width < min_width ? min_width : scaled_width;
}

// 默认高度按首页内容定（见上方常数），窗口放不下时再按显示器工作区收缩。
// gtk_window_set_default_size 收的是内容区尺寸，所以这里不需要补偿标题栏。
static void set_default_window_size(GtkWindow* window) {
  int height = kComfortableContentHeight;
  int min_width = kMinWindowWidth;
  int min_height = kMinWindowHeight;

  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window));
  if (display == nullptr) {
    display = gdk_display_get_default();
  }
  if (display != nullptr) {
    // 主显示器在 GDK 中固定为索引 0。
    GdkMonitor* monitor = gdk_display_get_monitor(display, 0);
    if (monitor != nullptr) {
      GdkRectangle workarea = {0, 0, 0, 0};
      gdk_monitor_get_workarea(monitor, &workarea);
      if (workarea.width > 0 && workarea.width < min_width) {
        min_width = workarea.width;
      }
      if (workarea.height > 0) {
        // 三重约束取最小：舒适高度 / 工作区占比上限 / 实际能放下的高度。
        const int max_height = workarea.height - kVerticalClearance;
        if (max_height > 0 && max_height < min_height) {
          min_height = max_height;
        }
        height = static_cast<int>(workarea.height * kMaxWorkAreaFraction);
        if (height > kComfortableContentHeight) {
          height = kComfortableContentHeight;
        }
        if (height > max_height) {
          height = max_height;
        }
      }
    }
  }

  if (height < kMinContentHeight) {
    height = kMinContentHeight;
  }
  if (height < min_height) {
    height = min_height;
  }

  GdkGeometry hints{};
  hints.min_width = min_width;
  hints.min_height = min_height;
  gtk_window_set_geometry_hints(window, nullptr, &hints, GDK_HINT_MIN_SIZE);
  gtk_window_set_default_size(window, landscape_width_for(height, min_width),
                              height);
}

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

static void set_application_icon(GtkWindow* window) {
  g_autoptr(GError) error = nullptr;
  g_autofree gchar* executable_path =
      g_file_read_link("/proc/self/exe", &error);
  if (executable_path == nullptr) {
    return;
  }

  g_autofree gchar* executable_dir = g_path_get_dirname(executable_path);
  g_autofree gchar* icon_path =
      g_build_filename(executable_dir, "data", "app_icon.png", nullptr);
  gtk_window_set_icon_from_file(window, icon_path, nullptr);
  gtk_window_set_default_icon_from_file(icon_path, nullptr);
}

static gboolean on_window_state(GtkWidget*, GdkEventWindowState* event,
                                FlMethodChannel* channel) {
  constexpr int square = GDK_WINDOW_STATE_MAXIMIZED | GDK_WINDOW_STATE_FULLSCREEN;
  if (event->changed_mask & square) {
    g_autoptr(FlValue) maximized = fl_value_new_bool(
        (event->new_window_state & square) != 0);
    fl_method_channel_invoke_method(channel, "windowState", maximized,
                                    nullptr, nullptr, nullptr);
  }
  return FALSE;
}

static void on_window_method_call(FlMethodChannel*, FlMethodCall* call,
                                  gpointer data) {
  GtkWindow* window = GTK_WINDOW(data);
  const gchar* method = fl_method_call_get_name(call);
  if (g_strcmp0(method, "minimize") == 0) {
    gtk_window_iconify(window);
  } else if (g_strcmp0(method, "toggleMaximize") == 0) {
    if (gtk_window_is_maximized(window)) {
      gtk_window_unmaximize(window);
    } else {
      gtk_window_maximize(window);
    }
  } else if (g_strcmp0(method, "closeWindow") == 0) {
    fl_method_call_respond_success(call, nullptr, nullptr);
    gtk_window_close(window);
    return;
  } else if (g_strcmp0(method, "startDragging") == 0) {
    GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window));
    GdkDevice* pointer = gdk_seat_get_pointer(gdk_display_get_default_seat(display));
    if (pointer != nullptr) {
      gint x = 0, y = 0;
      gdk_device_get_position(pointer, nullptr, &x, &y);
      gtk_window_begin_move_drag(window, 1, x, y, GDK_CURRENT_TIME);
    }
  } else if (g_strcmp0(method, "restartForPatch") == 0) {
    g_autofree gchar* executable = g_file_read_link("/proc/self/exe", nullptr);
    if (executable != nullptr) {
      execl(executable, executable, static_cast<char*>(nullptr));
    }
    g_autoptr(FlValue) failed = fl_value_new_bool(FALSE);
    fl_method_call_respond_success(call, failed, nullptr);
    return;
  } else {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  fl_method_call_respond_success(call, nullptr, nullptr);
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));

  // Use GTK client-side resize borders with the title controls inside Flutter.
  gtk_window_set_title(window, "Koyze");
  // Let Flutter clip the whole frame, including the caption, on X11 and Wayland.
  GtkWidget* root = GTK_WIDGET(window);
  GdkVisual* rgba = gdk_screen_get_rgba_visual(gtk_widget_get_screen(root));
  if (rgba) gtk_widget_set_visual(root, rgba);
  g_autoptr(GtkCssProvider) css = gtk_css_provider_new();
  gtk_css_provider_load_from_data(css,
      "window { background: transparent; }"
      "decoration { background: transparent; border-radius: 17px; }"
      "window.maximized decoration, window.fullscreen decoration { border-radius: 0; }",
      -1, nullptr);
  gtk_style_context_add_provider(gtk_widget_get_style_context(root),
      GTK_STYLE_PROVIDER(css), GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
  GtkWidget* titlebar = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
  gtk_widget_set_no_show_all(titlebar, TRUE);
  gtk_window_set_titlebar(window, titlebar);
  gtk_widget_hide(titlebar);

  set_default_window_size(window);
  set_application_icon(window);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color{0, 0, 0, 0};
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  // 媒体面板通道：与 Windows runner 使用同名通道和同一套方法语义，
  // Dart 侧因此只需要一份 DesktopMediaSession。
  FlEngine* engine = fl_view_get_engine(view);
  if (engine != nullptr) {
    g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
    g_autoptr(FlMethodChannel) window_channel = fl_method_channel_new(
        fl_engine_get_binary_messenger(engine), "koyze/window",
        FL_METHOD_CODEC(codec));
    fl_method_channel_set_method_call_handler(
        window_channel, on_window_method_call, window, nullptr);
    g_signal_connect_object(window, "window-state-event",
                            G_CALLBACK(on_window_state), window_channel,
                            static_cast<GConnectFlags>(0));

    FlMethodChannel* media_channel = fl_method_channel_new(
        fl_engine_get_binary_messenger(engine), "koyze/desktop_media",
        FL_METHOD_CODEC(codec));
    self->desktop_media = new DesktopMedia(media_channel);
    fl_method_channel_set_method_call_handler(
        media_channel, DesktopMedia::OnMethodCall, self->desktop_media,
        nullptr);
    g_object_unref(media_channel);

    FlMethodChannel* lyric_channel = fl_method_channel_new(
        fl_engine_get_binary_messenger(engine), "koyze/desktop_lyric",
        FL_METHOD_CODEC(codec));
    self->desktop_lyric_window = new DesktopLyricWindow(lyric_channel);
    fl_method_channel_set_method_call_handler(
        lyric_channel, DesktopLyricWindow::OnMethodCall,
        self->desktop_lyric_window, nullptr);
    g_object_unref(lyric_channel);
  }

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application startup.

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  delete self->desktop_lyric_window;
  self->desktop_lyric_window = nullptr;
  delete self->desktop_media;
  self->desktop_media = nullptr;
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {
  self->dart_entrypoint_arguments = nullptr;
  self->desktop_media = nullptr;
  self->desktop_lyric_window = nullptr;
}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_NON_UNIQUE, nullptr));
}
