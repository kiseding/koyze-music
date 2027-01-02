#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#include <unistd.h>

#include "desktop_media.h"
#include "desktop_lyric_window.h"
#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  GtkWindow* window;
  FlMethodChannel* files_channel;
  GPtrArray* pending_files;
  gboolean files_ready;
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

static gboolean on_button_press(GtkWidget* widget, GdkEventButton* event,
                                gpointer) {
  if (event != nullptr && event->button == 1) {
    g_object_set_data(G_OBJECT(widget), "koyze-last-button-time",
                      GUINT_TO_POINTER(event->time));
  }
  return FALSE;
}

static void send_pending_or_open_files(MyApplication* self,
                                       GPtrArray* paths) {
  if (paths == nullptr || paths->len == 0) return;
  if (self->files_ready && self->files_channel != nullptr) {
    g_autoptr(FlValue) list = fl_value_new_list();
    for (guint i = 0; i < paths->len; ++i) {
      const gchar* path = static_cast<const gchar*>(g_ptr_array_index(paths, i));
      if (path != nullptr && *path != '\0') {
        fl_value_append_take(list, fl_value_new_string(path));
      }
    }
    if (fl_value_get_length(list) > 0) {
      fl_method_channel_invoke_method(self->files_channel, "open", list,
                                      nullptr, nullptr, nullptr);
    }
    return;
  }
  if (self->pending_files == nullptr) {
    self->pending_files = g_ptr_array_new_with_free_func(g_free);
  }
  for (guint i = 0; i < paths->len; ++i) {
    const gchar* path = static_cast<const gchar*>(g_ptr_array_index(paths, i));
    if (path != nullptr && *path != '\0') {
      g_ptr_array_add(self->pending_files, g_strdup(path));
    }
  }
}

static void on_files_method_call(FlMethodChannel*, FlMethodCall* call,
                                 gpointer data) {
  MyApplication* self = MY_APPLICATION(data);
  if (g_strcmp0(fl_method_call_get_name(call), "takePending") != 0) {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  self->files_ready = TRUE;
  g_autoptr(FlValue) list = fl_value_new_list();
  if (self->pending_files != nullptr) {
    for (guint i = 0; i < self->pending_files->len; ++i) {
      const gchar* path = static_cast<const gchar*>(
          g_ptr_array_index(self->pending_files, i));
      if (path != nullptr && *path != '\0') {
        fl_value_append_take(list, fl_value_new_string(path));
      }
    }
    g_ptr_array_set_size(self->pending_files, 0);
  }
  fl_method_call_respond_success(call, list, nullptr);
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
    GdkSeat* seat =
        display != nullptr ? gdk_display_get_default_seat(display) : nullptr;
    GdkDevice* pointer =
        seat != nullptr ? gdk_seat_get_pointer(seat) : nullptr;
    if (pointer != nullptr) {
      gint x = 0, y = 0;
      gdk_device_get_position(pointer, nullptr, &x, &y);
      const guint32 last_time = GPOINTER_TO_UINT(
          g_object_get_data(G_OBJECT(window), "koyze-last-button-time"));
      gtk_window_begin_move_drag(
          window, 1, x, y, last_time != 0 ? last_time : GDK_CURRENT_TIME);
    }
  } else if (g_strcmp0(method, "restartForPatch") == 0) {
    g_autofree gchar* executable = g_file_read_link("/proc/self/exe", nullptr);
    if (executable != nullptr) {
      // 主动断开单实例 D-Bus 连接，确保新进程映像启动时能立刻接管主实例身份。
      GtkApplication* app = gtk_window_get_application(window);
      GDBusConnection* conn =
          app != nullptr ? g_application_get_dbus_connection(G_APPLICATION(app))
                         : nullptr;
      if (conn != nullptr) {
        g_dbus_connection_close_sync(conn, nullptr, nullptr);
      }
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

static void on_main_window_destroy(GtkWidget*, gpointer data) {
  MyApplication* self = MY_APPLICATION(data);
  self->window = nullptr;
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  if (self->window != nullptr) {
    gtk_window_present(self->window);
    return;
  }
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  self->window = window;
  g_signal_connect(window, "destroy", G_CALLBACK(on_main_window_destroy), self);

  // Use GTK client-side resize borders with the title controls inside Flutter.
  gtk_window_set_title(window, "Koyze");
  // Let Flutter clip the whole frame, including the caption, on X11 and Wayland.
  GtkWidget* root = GTK_WIDGET(window);
  GdkScreen* screen = gtk_widget_get_screen(root);
  GdkVisual* rgba = gdk_screen_get_rgba_visual(screen);
  if (rgba) gtk_widget_set_visual(root, rgba);
  gtk_style_context_add_class(gtk_widget_get_style_context(root), "koyze-main");
  g_autoptr(GtkCssProvider) css = gtk_css_provider_new();
  gtk_css_provider_load_from_data(css,
      "window.koyze-main { background: transparent; }"
      "window.koyze-main decoration { background: transparent; border-radius: 17px; }"
      "window.koyze-main.maximized decoration, window.koyze-main.fullscreen decoration { border-radius: 0; }",
      -1, nullptr);
  gtk_style_context_add_provider_for_screen(
      screen, GTK_STYLE_PROVIDER(css), GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
  g_signal_connect(root, "button-press-event", G_CALLBACK(on_button_press),
                   nullptr);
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

    self->files_channel = fl_method_channel_new(
        fl_engine_get_binary_messenger(engine), "koyze/audio_files",
        FL_METHOD_CODEC(codec));
    fl_method_channel_set_method_call_handler(
        self->files_channel, on_files_method_call, self, nullptr);
  }

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::command_line.
// 单实例模式：首次启动传参给 Dart 入口并拉起主窗；再次从文件管理器打开音频时，
// 由主实例唤醒窗口并通过 koyze/audio_files 通道转发文件路径。
static gint my_application_command_line(GApplication* application,
                                        GApplicationCommandLine* command_line) {
  MyApplication* self = MY_APPLICATION(application);
  gint argc = 0;
  g_auto(GStrv) argv =
      g_application_command_line_get_arguments(command_line, &argc);
  if (self->window == nullptr) {
    g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
    if (argc > 1) {
      GPtrArray* args = g_ptr_array_new_with_free_func(g_free);
      for (gint i = 1; i < argc; ++i) {
        if (argv[i][0] != '-') {
          g_autoptr(GFile) file =
              g_application_command_line_create_file_for_arg(command_line,
                                                             argv[i]);
          gchar* path = file != nullptr ? g_file_get_path(file) : nullptr;
          g_ptr_array_add(args, path != nullptr ? path : g_strdup(argv[i]));
        } else {
          g_ptr_array_add(args, g_strdup(argv[i]));
        }
      }
      g_ptr_array_add(args, nullptr);
      self->dart_entrypoint_arguments =
          reinterpret_cast<char**>(g_ptr_array_free(args, FALSE));
    }
    g_application_activate(application);
    return 0;
  }

  gtk_window_present(self->window);
  if (argc > 1) {
    g_autoptr(GPtrArray) paths = g_ptr_array_new_with_free_func(g_free);
    for (gint i = 1; i < argc; ++i) {
      if (argv[i][0] == '-') continue;
      g_autoptr(GFile) file =
          g_application_command_line_create_file_for_arg(command_line, argv[i]);
      gchar* path = file != nullptr ? g_file_get_path(file) : nullptr;
      if (path != nullptr) {
        g_ptr_array_add(paths, path);
      }
    }
    send_pending_or_open_files(self, paths);
  }
  return 0;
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
  g_clear_pointer(&self->pending_files, g_ptr_array_unref);
  if (self->files_channel != nullptr) {
    fl_method_channel_set_method_call_handler(self->files_channel, nullptr,
                                              nullptr, nullptr);
    g_clear_object(&self->files_channel);
  }
  self->files_ready = FALSE;
  self->window = nullptr;
  delete self->desktop_lyric_window;
  self->desktop_lyric_window = nullptr;
  delete self->desktop_media;
  self->desktop_media = nullptr;
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->command_line = my_application_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {
  self->dart_entrypoint_arguments = nullptr;
  self->window = nullptr;
  self->files_channel = nullptr;
  self->pending_files = nullptr;
  self->files_ready = FALSE;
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
                                     G_APPLICATION_HANDLES_COMMAND_LINE,
                                     nullptr));
}
