// Copyright 2024 Koyze Contributors
// Licensed under the Apache License, Version 2.0

#include "desktop_lyric_window.h"

#include <cairo/cairo.h>
#include <fontconfig/fontconfig.h>
#include <pango/pangocairo.h>
#include <pango/pangofc-fontmap.h>

#include <algorithm>
#include <cmath>

namespace {

// 通道由 my_application.cc 创建后传给本类，这里不再重复定义常量。
constexpr int kDefaultWidth = 720;
constexpr int kDefaultHeight = 116;
constexpr int kMinFontSize = 16;
constexpr int kMaxFontSize = 72;

std::string StringOf(FlValue* map, const char* key) {
  if (map == nullptr || fl_value_get_type(map) != FL_VALUE_TYPE_MAP) {
    return std::string();
  }
  FlValue* value = fl_value_lookup_string(map, key);
  if (value == nullptr || fl_value_get_type(value) != FL_VALUE_TYPE_STRING) {
    return std::string();
  }
  const gchar* text = fl_value_get_string(value);
  return text == nullptr ? std::string() : std::string(text);
}

int64_t IntOf(FlValue* map, const char* key, int64_t fallback) {
  if (map == nullptr || fl_value_get_type(map) != FL_VALUE_TYPE_MAP) {
    return fallback;
  }
  FlValue* value = fl_value_lookup_string(map, key);
  if (value == nullptr) return fallback;
  if (fl_value_get_type(value) == FL_VALUE_TYPE_INT) {
    return fl_value_get_int(value);
  }
  if (fl_value_get_type(value) == FL_VALUE_TYPE_FLOAT) {
    return static_cast<int64_t>(fl_value_get_float(value));
  }
  return fallback;
}

double DoubleOf(FlValue* map, const char* key, double fallback) {
  if (map == nullptr || fl_value_get_type(map) != FL_VALUE_TYPE_MAP) {
    return fallback;
  }
  FlValue* value = fl_value_lookup_string(map, key);
  if (value == nullptr) return fallback;
  if (fl_value_get_type(value) == FL_VALUE_TYPE_FLOAT) {
    return fl_value_get_float(value);
  }
  if (fl_value_get_type(value) == FL_VALUE_TYPE_INT) {
    return static_cast<double>(fl_value_get_int(value));
  }
  return fallback;
}

bool BoolOf(FlValue* map, const char* key, bool fallback) {
  if (map == nullptr || fl_value_get_type(map) != FL_VALUE_TYPE_MAP) {
    return fallback;
  }
  FlValue* value = fl_value_lookup_string(map, key);
  if (value == nullptr || fl_value_get_type(value) != FL_VALUE_TYPE_BOOL) {
    return fallback;
  }
  return fl_value_get_bool(value);
}

// Dart 字符串下标是 UTF-16 单位，Pango 使用 UTF-8 字节下标。
int ByteOffset(const std::string& text, int units) {
  const char* begin = text.c_str();
  const char* p = begin;
  while (*p && units > 0) {
    units -= g_utf8_get_char(p) > 0xffff ? 2 : 1;
    p = g_utf8_next_char(p);
  }
  return static_cast<int>(p - begin);
}

void DrawLine(cairo_t* cr, PangoFontMap* map, const std::string& families,
              const std::string& text, double center_y,
              int font_size, double alpha, bool bold, int width,
              int start = 0, int end = 0, int fill = -1,
              const DesktopLyricVisual& visual = {}) {
  if (text.empty()) return;
  PangoLayout* layout;
  if (map) {
    PangoContext* context = pango_font_map_create_context(map);
    pango_cairo_update_context(cr, context);
    layout = pango_layout_new(context);
    g_object_unref(context);
  } else {
    layout = pango_cairo_create_layout(cr);
  }
  PangoFontDescription* desc = pango_font_description_new();
  const std::string stack = families +
      "Inter,Noto Sans,Ubuntu,Cantarell,Source Han Sans SC,"
      "Noto Sans CJK SC,Noto Sans SC,WenQuanYi Micro Hei,Sans";
  pango_font_description_set_family(desc, stack.c_str());
  pango_font_description_set_weight(
      desc, map ? (bold ? PANGO_WEIGHT_SEMIBOLD : PANGO_WEIGHT_MEDIUM)
                : (bold ? PANGO_WEIGHT_BOLD : PANGO_WEIGHT_SEMIBOLD));
  pango_layout_set_single_paragraph_mode(layout, TRUE);
  pango_layout_set_text(layout, text.c_str(), -1);
  auto set_size = [&](int size) {
    pango_font_description_set_absolute_size(desc, size * PANGO_SCALE);
    pango_layout_set_font_description(layout, desc);
  };
  set_size(font_size);
  int w = 0, h = 0;
  pango_layout_get_pixel_size(layout, &w, &h);
  const int available = std::max(1, width - (bold ? 72 : 36));
  if (w > available) {
    font_size = std::max(13, font_size * available / w);
    set_size(font_size);
    pango_layout_get_pixel_size(layout, &w, &h);
    if (w > available) {
      pango_layout_set_width(layout, available * PANGO_SCALE);
      pango_layout_set_alignment(layout, PANGO_ALIGN_LEFT);
      pango_layout_set_ellipsize(layout, PANGO_ELLIPSIZE_END);
      pango_layout_set_height(layout, -1);
      pango_layout_get_pixel_size(layout, &w, &h);
    }
  }
  cairo_save(cr);
  alpha *= visual.alpha / 1000.0;
  cairo_translate(cr, width / 2.0, center_y + visual.offset);
  cairo_scale(cr, visual.zoom / 1000.0, visual.zoom / 1000.0);
  cairo_translate(cr, -w / 2.0, -h / 2.0);
  cairo_set_line_join(cr, CAIRO_LINE_JOIN_ROUND);
  const double stroke = std::max(2.0, font_size * 0.095);
  auto x_at = [&](int offset) {
    PangoRectangle cursor{};
    pango_layout_get_cursor_pos(layout, ByteOffset(text, offset), &cursor, nullptr);
    return cursor.x / double(PANGO_SCALE);
  };
  const bool timed = fill >= 0 && end > start;
  const double left = timed ? x_at(start) : 0;
  const double right = timed ? x_at(end) : 0;
  const double lo = std::min(left, right), hi = std::max(left, right);
  const double t = timed ? std::clamp(fill, 0, 1000) / 1000.0 : 0.0;
  auto ink = [&](int rgb, double opacity) {
    cairo_set_source_rgba(cr, (rgb >> 16) / 255.0, ((rgb >> 8) & 255) / 255.0,
                          (rgb & 255) / 255.0, opacity);
  };
  auto draw = [&](double from, double to, bool active, bool lit) {
    cairo_save(cr);
    cairo_rectangle(cr, from, -h, to - from, 3 * h);
    cairo_clip(cr);
    if (active) {
      cairo_translate(cr, 0, h / 2.0 - visual.lift * font_size / 1000.0);
      cairo_scale(cr, 1, visual.scale / 1000.0);
      cairo_translate(cr, 0, -h / 2.0);
    }
    cairo_move_to(cr, 0, 0);
    pango_cairo_layout_path(cr, layout);
    if (active && visual.glow) {
      for (int i = 3; i > 0; --i) {
        ink(visual.edge, alpha * visual.glow * 0.00015);
        cairo_set_line_width(cr, stroke + i * 3);
        cairo_stroke_preserve(cr);
      }
    }
    cairo_set_line_width(cr, stroke);
    cairo_set_source_rgba(cr, 0.04, 0.05, 0.08, alpha * 0.85);
    cairo_stroke_preserve(cr);
    const double softness = visual.blur + (visual.mist && !lit ? 2 * (active ? 1-t : 1) : 0);
    // Color both the soft stroke and the fill without a white underpainting.
    auto set_ink = [&](double opacity) {
      if (!active || t <= 0 || t >= 1) {
        ink(lit || (active && t >= 1) ? visual.accent : 0xffffff, opacity);
        return;
      }
      const double edge = left + (right - left) * t;
      const double feather = std::max(0.1, std::min(9.0, (hi-lo) * 0.28) *
                                      std::sin(M_PI * t)) * (left > right ? -1 : 1);
      auto* sweep = cairo_pattern_create_linear(edge - feather, 0, edge + feather, 0);
      auto stop = [&](double position, int rgb) {
        cairo_pattern_add_color_stop_rgba(sweep, position, (rgb >> 16) / 255.0,
            ((rgb >> 8) & 255) / 255.0, (rgb & 255) / 255.0, opacity);
      };
      stop(0, visual.accent);
      stop(0.55, visual.edge);
      stop(1, 0xffffff);
      cairo_set_source(cr, sweep);
      cairo_pattern_destroy(sweep);
    };
    if (softness > 0) {
      set_ink(alpha * 0.22);
      cairo_set_line_width(cr, softness * 1.6);
      cairo_stroke_preserve(cr);
    }
    set_ink(alpha / (1 + softness * 0.35));
    cairo_fill(cr);
    cairo_restore(cr);
  };
  if (timed) {
    draw(-font_size, lo, false, true);
    draw(lo, hi, true, false);
    draw(hi, w + font_size, false, false);
  } else {
    draw(-font_size, w + font_size, false, false);
  }
  cairo_restore(cr);
  pango_font_description_free(desc);
  g_object_unref(layout);
}

}  // namespace

DesktopLyricWindow::DesktopLyricWindow(FlMethodChannel* channel) {
  channel_ = channel == nullptr ? nullptr : FL_METHOD_CHANNEL(g_object_ref(channel));
}

DesktopLyricWindow::~DesktopLyricWindow() {
  DestroyWindow();
  g_clear_object(&font_map_);
  if (channel_ != nullptr) {
    fl_method_channel_set_method_call_handler(channel_, nullptr, nullptr,
                                              nullptr);
    g_object_unref(channel_);
    channel_ = nullptr;
  }
}

void DesktopLyricWindow::EnsureWindow() {
  if (window_ != nullptr) return;

  // GTK_WINDOW_POPUP：无边框、不接受焦点、窗口管理器不接管。用它而不是
  // GTK_WINDOW_TOPLEVEL + 一堆 hint，是因为 popup 天然不会进任务栏和
  // alt-tab 列表，正好是桌面歌词要的语义。
  window_ = gtk_window_new(GTK_WINDOW_POPUP);
  gtk_window_set_default_size(GTK_WINDOW(window_), kDefaultWidth, kDefaultHeight);
  gtk_window_set_keep_above(GTK_WINDOW(window_), TRUE);
  gtk_window_set_decorated(GTK_WINDOW(window_), FALSE);
  gtk_window_set_skip_taskbar_hint(GTK_WINDOW(window_), TRUE);
  gtk_window_set_skip_pager_hint(GTK_WINDOW(window_), TRUE);
  gtk_window_set_accept_focus(GTK_WINDOW(window_), FALSE);
  gtk_window_set_focus_on_map(GTK_WINDOW(window_), FALSE);
  // 每像素透明：歌词窗背景必须完全透，否则会出现一块黑底。
  gtk_widget_set_app_paintable(window_, TRUE);
  GdkScreen* screen = gtk_widget_get_screen(window_);
  if (screen != nullptr) {
    GdkVisual* visual = gdk_screen_get_rgba_visual(screen);
    if (visual != nullptr) {
      gtk_widget_set_visual(window_, visual);
    }
  }

  area_ = gtk_drawing_area_new();
  gtk_widget_set_size_request(area_, kDefaultWidth, kDefaultHeight);
  gtk_container_add(GTK_CONTAINER(window_), area_);

  gtk_widget_add_events(area_, GDK_BUTTON_PRESS_MASK |
                                   GDK_BUTTON_RELEASE_MASK |
                                   GDK_ENTER_NOTIFY_MASK |
                                   GDK_LEAVE_NOTIFY_MASK |
                                   GDK_POINTER_MOTION_MASK |
                                   GDK_SCROLL_MASK |
                                   GDK_SMOOTH_SCROLL_MASK);

  g_signal_connect(area_, "draw", G_CALLBACK(OnDraw), this);
  g_signal_connect(area_, "enter-notify-event", G_CALLBACK(OnHover), this);
  g_signal_connect(area_, "leave-notify-event", G_CALLBACK(OnHover), this);
  g_signal_connect(area_, "button-press-event", G_CALLBACK(OnButtonPress), this);
  g_signal_connect(area_, "button-release-event", G_CALLBACK(OnButtonRelease),
                   this);
  g_signal_connect(area_, "motion-notify-event", G_CALLBACK(OnMotion), this);
  g_signal_connect(area_, "scroll-event", G_CALLBACK(OnScroll), this);
  g_signal_connect(window_, "delete-event", G_CALLBACK(OnDelete), this);

  // 放到屏幕底部居中，离任务栏留一点距离。
  GdkDisplay* display = gtk_widget_get_display(window_);
  if (display != nullptr) {
    GdkMonitor* monitor = gdk_display_get_primary_monitor(display);
    if (monitor == nullptr) monitor = gdk_display_get_monitor(display, 0);
    if (monitor != nullptr) {
      GdkRectangle workarea = {0, 0, 0, 0};
      gdk_monitor_get_workarea(monitor, &workarea);
      if (workarea.width > 0) {
        const int x = workarea.x + (workarea.width - kDefaultWidth) / 2;
        const int y = workarea.y + workarea.height - kDefaultHeight - 48;
        gtk_window_move(GTK_WINDOW(window_), x, y);
      }
    }
  }

  gtk_widget_show_all(window_);
}

void DesktopLyricWindow::DestroyWindow() {
  if (window_ == nullptr) return;
  if (menu_) {
    gtk_widget_destroy(menu_);
    menu_ = nullptr;
  }
  scroll_remainder_ = 0;
  gtk_widget_destroy(window_);
  window_ = nullptr;
  area_ = nullptr;
  hovered_ = false;
  dragging_ = false;
}

void DesktopLyricWindow::HandleMethodCall(FlMethodCall* method_call) {
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);
  g_autoptr(GError) error = nullptr;

  if (g_strcmp0(method, "show") == 0) {
    EnsureWindow();
    ApplyPosition(args);
    Redraw();
    fl_method_call_respond_success(method_call, nullptr, &error);
    return;
  }
  if (g_strcmp0(method, "hide") == 0) {
    DestroyWindow();
    fl_method_call_respond_success(method_call, nullptr, &error);
    return;
  }
  if (g_strcmp0(method, "update") == 0) {
    current_text_ = StringOf(args, "current");
    next_text_ = StringOf(args, "next");
    word_start_ = static_cast<int>(IntOf(args, "wordStart", 0));
    word_end_ = static_cast<int>(IntOf(args, "wordEnd", 0));
    visual_.Update([&](const char* key, int fallback) {
      return static_cast<int>(IntOf(args, key, fallback));
    });
    fill_ = static_cast<int>(IntOf(args, "fill", -1));
    Redraw();
    fl_method_call_respond_success(method_call, nullptr, &error);
    return;
  }
  if (g_strcmp0(method, "setPosition") == 0) {
    ApplyPosition(args);
    fl_method_call_respond_success(method_call, nullptr, &error);
    return;
  }
  if (g_strcmp0(method, "setStyle") == 0) {
    if (!StringOf(args, "settingsLabel").empty()) {
      increase_label_ = StringOf(args, "increaseLabel");
      decrease_label_ = StringOf(args, "decreaseLabel");
      settings_label_ = StringOf(args, "settingsLabel");
      lock_label_ = StringOf(args, "lockLabel");
      close_label_ = StringOf(args, "closeLabel");
    }
    ApplyFonts(args);
    ApplyStyle(IntOf(args, "fontSize", font_size_),
               DoubleOf(args, "opacity", opacity_),
               BoolOf(args, "locked", locked_));
    fl_method_call_respond_success(method_call, nullptr, &error);
    return;
  }
  fl_method_call_respond_not_implemented(method_call, &error);
}

void DesktopLyricWindow::ApplyPosition(FlValue* args) {
  if (window_ == nullptr) return;
  const auto x = IntOf(args, "x", G_MININT);
  const auto y = IntOf(args, "y", G_MININT);
  if (x == G_MININT || y == G_MININT) return;
  gint width = kDefaultWidth;
  gint height = kDefaultHeight;
  gtk_window_get_size(GTK_WINDOW(window_), &width, &height);
  gtk_window_move(GTK_WINDOW(window_), static_cast<int>(x) + (kDefaultWidth - width) / 2,
                  static_cast<int>(y) + (kDefaultHeight - height) / 2);
}

void DesktopLyricWindow::ApplyFonts(FlValue* args) {
  const auto directory = StringOf(args, "fontDirectory");
  const auto path = StringOf(args, "fontPath");
  const auto family = StringOf(args, "fontFamily");
  if (directory == font_directory_ && path == font_path_ &&
      family == font_family_) return;
  font_directory_ = directory;
  font_path_ = path;
  font_family_ = family;
  g_clear_object(&font_map_);
  families_.clear();
  Redraw();
  if (directory.empty() && path.empty()) return;

  // Keep this font set local to the lyric window, including when switching
  // back to system fonts. The map retains its own reference to the config.
  FcConfig* config = FcInitLoadConfigAndFonts();
  if (!config) return;
  auto add = [config](const std::string& file) {
    return FcConfigAppFontAddFile(
        config, reinterpret_cast<const FcChar8*>(file.c_str()));
  };
  if (!family.empty() && !path.empty() && add(path)) families_ += family + ",";
  if (!directory.empty()) {
    if (add(directory + "/Inter-VF.ttf")) families_ += "Inter,";
    if (add(directory + "/SourceHanSansCN-VF.ttf")) {
      families_ += "Source Han Sans CN VF,";
    }
  }
  if (!families_.empty()) {
    font_map_ = pango_cairo_font_map_new_for_font_type(CAIRO_FONT_TYPE_FT);
    if (font_map_) {
      pango_fc_font_map_set_config(PANGO_FC_FONT_MAP(font_map_), config);
    } else {
      families_.clear();
    }
  }
  FcConfigDestroy(config);
}

void DesktopLyricWindow::ApplyStyle(int64_t font_size, double opacity,
                                    bool locked) {
  const int clamped = static_cast<int>(
      std::clamp<int64_t>(font_size, kMinFontSize, kMaxFontSize));
  const double clamped_opacity = std::clamp(opacity, 0.15, 1.0);
  const bool changed = clamped != font_size_ ||
                       std::abs(clamped_opacity - opacity_) > 0.001 ||
                       locked != locked_;
  font_size_ = clamped;
  opacity_ = clamped_opacity;
  locked_ = locked;

  if (window_ != nullptr) {
    ResizeForFont();
    if (locked_) {
      scroll_remainder_ = 0;
      if (menu_) gtk_menu_popdown(GTK_MENU(menu_));
      hovered_ = false;
      dragging_ = false;
    }
    // 锁定后整窗穿透，鼠标事件不再落到这里。
    GdkWindow* gdk_window = gtk_widget_get_window(window_);
    if (gdk_window != nullptr) {
      cairo_region_t* region = nullptr;
      if (locked_) {
        region = cairo_region_create();
      }
      gdk_window_input_shape_combine_region(gdk_window, region, 0, 0);
      if (region != nullptr) cairo_region_destroy(region);
    }
  }
  if (changed) Redraw();
}

void DesktopLyricWindow::ResizeForFont() {
  if (!window_) return;
  gint x = 0, y = 0;
  gint current_w = kDefaultWidth, current_h = kDefaultHeight;
  gtk_window_get_position(GTK_WINDOW(window_), &x, &y);
  gtk_window_get_size(GTK_WINDOW(window_), &current_w, &current_h);
  const int cx = x + current_w / 2;
  const int cy = y + current_h / 2;
  GdkMonitor* monitor = gdk_display_get_monitor_at_point(
      gtk_widget_get_display(window_), cx, cy);
  if (!monitor) return;
  GdkRectangle work{};
  gdk_monitor_get_workarea(monitor, &work);
  if (work.width <= 0 || work.height <= 0) return;
  const int width = std::min(work.width, font_size_ * 23 + 76);
  const int height = std::min(work.height, 2 * ((font_size_ * 23 + 19) / 20 + 14));
  gtk_widget_set_size_request(area_, width, height);
  gtk_window_resize(GTK_WINDOW(window_), width, height);
  gtk_window_move(GTK_WINDOW(window_),
                  std::clamp(cx - width / 2, work.x, work.x + work.width - width),
                  std::clamp(cy - height / 2, work.y, work.y + work.height - height));
}

void DesktopLyricWindow::Redraw() {
  if (area_ != nullptr) gtk_widget_queue_draw(area_);
}

void DesktopLyricWindow::EmitPosition() {
  if (window_ == nullptr) return;
  gint x = 0;
  gint y = 0;
  gint width = kDefaultWidth;
  gint height = kDefaultHeight;
  gtk_window_get_position(GTK_WINDOW(window_), &x, &y);
  gtk_window_get_size(GTK_WINDOW(window_), &width, &height);
  // 沿用固定尺寸时的坐标基准，重开后按中心还原。
  x += (width - kDefaultWidth) / 2;
  y += (height - kDefaultHeight) / 2;
  g_autoptr(FlValue) payload = fl_value_new_map();
  fl_value_set_string_take(payload, "x", fl_value_new_int(x));
  fl_value_set_string_take(payload, "y", fl_value_new_int(y));
  SendEvent("position", payload);
}

void DesktopLyricWindow::SendEvent(const char* event, FlValue* payload) {
  if (channel_ == nullptr) return;
  g_autoptr(FlValue) map = fl_value_new_map();
  fl_value_set_string_take(map, "event", fl_value_new_string(event));
  if (payload != nullptr) {
    fl_value_set_string_take(map, "payload", fl_value_ref(payload));
  }
  fl_method_channel_invoke_method(channel_, "event", map, nullptr, nullptr,
                                  nullptr);
}

gboolean DesktopLyricWindow::OnDraw(GtkWidget* widget, cairo_t* cr,
                                    gpointer user_data) {
  auto* self = static_cast<DesktopLyricWindow*>(user_data);
  if (self == nullptr) return FALSE;

  GtkAllocation allocation;
  gtk_widget_get_allocation(widget, &allocation);
  const int width = allocation.width;
  const int height = allocation.height;
  if (width <= 0 || height <= 0) return FALSE;

  // 透明底 + 一层很淡的黑，保证浅色壁纸上白字也看得清。
  cairo_set_operator(cr, CAIRO_OPERATOR_SOURCE);
  cairo_set_source_rgba(cr, 0, 0, 0, 0);
  cairo_paint(cr);
  cairo_set_operator(cr, CAIRO_OPERATOR_OVER);
  cairo_set_source_rgba(cr, 0, 0, 0, 0.28 * self->opacity_);
  const double radius = 14;
  cairo_new_sub_path(cr);
  cairo_arc(cr, width - radius, radius, radius, -M_PI / 2, 0);
  cairo_arc(cr, width - radius, height - radius, radius, 0, M_PI / 2);
  cairo_arc(cr, radius, height - radius, radius, M_PI / 2, M_PI);
  cairo_arc(cr, radius, radius, radius, M_PI, 3 * M_PI / 2);
  cairo_close_path(cr);
  cairo_fill(cr);

  if (self->hovered_ && !self->locked_) {
    cairo_save(cr);
    cairo_arc(cr, 19, 19, 13, 0, 2 * M_PI);
    cairo_set_source_rgba(cr, 0.08, 0.09, 0.12, 0.8);
    cairo_fill(cr);
    cairo_set_source_rgb(cr, 1, 1, 1);
    cairo_set_line_width(cr, 1.8);
    cairo_set_line_cap(cr, CAIRO_LINE_CAP_ROUND);
    cairo_move_to(cr, 16, 19);
    cairo_line_to(cr, 16, 16);
    cairo_arc(cr, 19.5, 16, 3.5, M_PI, 2 * M_PI);
    cairo_stroke(cr);
    cairo_rectangle(cr, 14, 18, 11, 8);
    cairo_fill(cr);
    cairo_restore(cr);
  }

  const int size = self->font_size_;
  const int preview = std::max(14, size * 2 / 3);
  const double center = height / 2.0;
  const double gap = std::max(5, size / 6);
  const double y = self->next_text_.empty() ? center : center - preview * 0.62 - gap / 2;
  DrawLine(cr, self->font_map_, self->families_,
           self->current_text_.empty() ? "Koyze" : self->current_text_,
           y, size, self->opacity_, true, width, self->word_start_,
           self->word_end_, self->fill_, self->visual_);
  DrawLine(cr, self->font_map_, self->families_, self->next_text_,
           center + size * 0.62 + gap / 2, preview,
           self->opacity_ * 0.8, false, width);
  return TRUE;
}

gboolean DesktopLyricWindow::OnButtonPress(GtkWidget* widget,
                                           GdkEventButton* event,
                                           gpointer user_data) {
  auto* self = static_cast<DesktopLyricWindow*>(user_data);
  if (self == nullptr) return FALSE;

  if (self->locked_) return FALSE;
  if (gdk_event_triggers_context_menu(reinterpret_cast<GdkEvent*>(event))) {
    self->ShowMenu(event);
    return TRUE;
  }
  if (event->button == 1) {
    if (self->hovered_ && event->x >= 6 && event->x <= 32 &&
        event->y >= 6 && event->y <= 32) {
      self->SendEvent("lock", nullptr);
      return TRUE;
    }
    self->dragging_ = true;
    self->drag_x_ = event->x_root;
    self->drag_y_ = event->y_root;
    return TRUE;
  }
  if (event->button == 2 && self->window_ != nullptr) {
    // 中键回到屏幕默认位置。
    GdkDisplay* display = gtk_widget_get_display(self->window_);
    GdkMonitor* monitor = display == nullptr
        ? nullptr
        : gdk_display_get_primary_monitor(display);
    if (monitor == nullptr && display != nullptr) {
      monitor = gdk_display_get_monitor(display, 0);
    }
    if (monitor != nullptr) {
      GdkRectangle workarea = {0, 0, 0, 0};
      gdk_monitor_get_workarea(monitor, &workarea);
      gtk_window_move(GTK_WINDOW(self->window_),
                      workarea.x + (workarea.width - gtk_widget_get_allocated_width(widget)) / 2,
                      workarea.y + workarea.height - gtk_widget_get_allocated_height(widget) - 48);
    }
    self->EmitPosition();
    return TRUE;
  }
  return FALSE;
}

gboolean DesktopLyricWindow::OnButtonRelease(GtkWidget* widget,
                                             GdkEventButton* event,
                                             gpointer user_data) {
  auto* self = static_cast<DesktopLyricWindow*>(user_data);
  if (self == nullptr) return FALSE;
  if (event->button == 1 && self->dragging_) {
    self->dragging_ = false;
    self->ResizeForFont();
    // 拖动结束时才回报位置，拖动过程中不回报：否则 Dart 侧每秒写一次
    // shared_preferences，一次拖动就是几十次磁盘写入。
    self->EmitPosition();
    return TRUE;
  }
  return FALSE;
}

gboolean DesktopLyricWindow::OnMotion(GtkWidget* widget, GdkEventMotion* event,
                                      gpointer user_data) {
  auto* self = static_cast<DesktopLyricWindow*>(user_data);
  if (self == nullptr || !self->dragging_ || self->window_ == nullptr) {
    return FALSE;
  }
  gint x = 0;
  gint y = 0;
  gtk_window_get_position(GTK_WINDOW(self->window_), &x, &y);
  gtk_window_move(GTK_WINDOW(self->window_),
                  x + static_cast<int>(event->x_root - self->drag_x_),
                  y + static_cast<int>(event->y_root - self->drag_y_));
  self->drag_x_ = event->x_root;
  self->drag_y_ = event->y_root;
  return TRUE;
}

gboolean DesktopLyricWindow::OnHover(GtkWidget* widget, GdkEventCrossing* event,
                                    gpointer user_data) {
  auto* self = static_cast<DesktopLyricWindow*>(user_data);
  self->hovered_ = !self->locked_ && event->type == GDK_ENTER_NOTIFY;
  self->Redraw();
  return FALSE;
}

void DesktopLyricWindow::ChangeFontSize(int delta) {
  if (locked_) return;
  const int previous = font_size_;
  const int size = std::clamp(previous + delta, kMinFontSize, kMaxFontSize);
  if (size == previous) return;
  ApplyStyle(size, opacity_, locked_);
  g_autoptr(FlValue) payload = fl_value_new_map();
  fl_value_set_string_take(payload, "fontSize", fl_value_new_int(font_size_));
  SendEvent("style", payload);
}

void DesktopLyricWindow::ShowMenu(GdkEventButton* event) {
  if (settings_label_.empty()) return;
  if (menu_) gtk_widget_destroy(menu_);
  menu_ = gtk_menu_new();
  gtk_menu_attach_to_widget(GTK_MENU(menu_), area_, nullptr);
  auto add = [this](const std::string& label, const char* action,
                    bool enabled = true) {
    GtkWidget* item = gtk_menu_item_new_with_label(label.c_str());
    gtk_widget_set_name(item, action);
    gtk_widget_set_sensitive(item, enabled);
    g_signal_connect(item, "activate", G_CALLBACK(OnMenuAction), this);
    gtk_menu_shell_append(GTK_MENU_SHELL(menu_), item);
  };
  add(increase_label_, "increase", font_size_ < kMaxFontSize);
  add(decrease_label_, "decrease", font_size_ > kMinFontSize);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu_), gtk_separator_menu_item_new());
  add(settings_label_, "settings");
  add(lock_label_, "lock");
  add(close_label_, "closed");
  gtk_widget_show_all(menu_);
  gtk_menu_popup_at_pointer(GTK_MENU(menu_), reinterpret_cast<GdkEvent*>(event));
}

void DesktopLyricWindow::OnMenuAction(GtkWidget* item, gpointer user_data) {
  auto* self = static_cast<DesktopLyricWindow*>(user_data);
  if (self->locked_) return;
  const char* action = gtk_widget_get_name(item);
  if (g_str_equal(action, "increase")) {
    self->ChangeFontSize(2);
  } else if (g_str_equal(action, "decrease")) {
    self->ChangeFontSize(-2);
  } else {
    if (g_str_equal(action, "settings")) {
      auto* app = g_application_get_default();
      if (GTK_IS_APPLICATION(app)) {
        GtkWindow* main = gtk_application_get_active_window(GTK_APPLICATION(app));
        if (main) gtk_window_present_with_time(main, gtk_get_current_event_time());
      }
    }
    self->SendEvent(action, nullptr);
  }
}

gboolean DesktopLyricWindow::OnScroll(GtkWidget*, GdkEventScroll* event,
                                      gpointer user_data) {
  auto* self = static_cast<DesktopLyricWindow*>(user_data);
  if (self == nullptr || self->locked_) return FALSE;
  if (event->direction == GDK_SCROLL_SMOOTH) {
    if (event->is_stop) {
      self->scroll_remainder_ = 0;
      return TRUE;
    }
    if (std::abs(event->delta_y) <= std::abs(event->delta_x)) return FALSE;
    self->scroll_remainder_ -= event->delta_y;
    const int steps = static_cast<int>(self->scroll_remainder_);
    self->scroll_remainder_ -= steps;
    if (steps != 0) self->ChangeFontSize(steps * 2);
    return TRUE;
  }
  if (event->direction != GDK_SCROLL_UP &&
      event->direction != GDK_SCROLL_DOWN) return FALSE;
  self->ChangeFontSize(event->direction == GDK_SCROLL_UP ? 2 : -2);
  return TRUE;
}

gboolean DesktopLyricWindow::OnDelete(GtkWidget* widget, GdkEvent* event,
                                      gpointer user_data) {
  auto* self = static_cast<DesktopLyricWindow*>(user_data);
  if (self != nullptr) self->SendEvent("closed", nullptr);
  return TRUE;  // 不销毁，由 Dart 侧决定是隐藏还是保留。
}

void DesktopLyricWindow::OnMethodCall(FlMethodChannel* channel,
                                      FlMethodCall* method_call,
                                      gpointer user_data) {
  auto* self = static_cast<DesktopLyricWindow*>(user_data);
  if (self == nullptr) return;
  self->HandleMethodCall(method_call);
}
