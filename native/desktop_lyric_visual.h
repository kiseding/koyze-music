#pragma once

// Shared wire format from lyricVisualFrame. Colors are 0xRRGGBB.
struct DesktopLyricVisual {
  int accent = 0xffffff;
  int edge = 0xffffff;
  int lift = 0;
  int scale = 1000;
  int glow = 0;
  bool mist = false;
  int alpha = 1000;
  int offset = 0;
  int zoom = 1000;
  int blur = 0;

  template <typename Read>
  void Update(Read read) {
    accent = read("accent", 0xffffff);
    edge = read("edgeColor", accent);
    lift = read("lift", 0);
    scale = read("scale", 1000);
    glow = read("glow", 0);
    mist = read("mist", 0) != 0;
    alpha = read("lineAlpha", 1000);
    offset = read("lineOffset", 0);
    zoom = read("lineScale", 1000);
    blur = read("lineBlur", 0);
  }
};
