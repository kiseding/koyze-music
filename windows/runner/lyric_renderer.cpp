#include "lyric_renderer.h"

#include <d2d1.h>
#include <dwrite_3.h>
#include <wrl.h>
#include <algorithm>
#include <cmath>
#include <vector>

using Microsoft::WRL::ComPtr;

namespace {
// DirectWrite shapes the line once, including mixed-script fallback. Reuse
// those exact outlines for the stroke, fill and moving karaoke boundary.
struct Run {
  ComPtr<ID2D1PathGeometry> path;
  float x, y;
};

class Outlines final : public Microsoft::WRL::RuntimeClass<
    Microsoft::WRL::RuntimeClassFlags<Microsoft::WRL::ClassicCom>,
    IDWriteTextRenderer> {
 public:
  ID2D1Factory* factory = nullptr;
  std::vector<Run> runs;

  HRESULT STDMETHODCALLTYPE DrawGlyphRun(void*, FLOAT x, FLOAT y,
      DWRITE_MEASURING_MODE, const DWRITE_GLYPH_RUN* g,
      const DWRITE_GLYPH_RUN_DESCRIPTION*, IUnknown*) override {
    ComPtr<ID2D1PathGeometry> path;
    ComPtr<ID2D1GeometrySink> sink;
    HRESULT hr = factory->CreatePathGeometry(&path);
    if (SUCCEEDED(hr)) hr = path->Open(&sink);
    if (SUCCEEDED(hr)) hr = g->fontFace->GetGlyphRunOutline(
        g->fontEmSize, g->glyphIndices, g->glyphAdvances, g->glyphOffsets,
        g->glyphCount, g->isSideways, g->bidiLevel & 1, sink.Get());
    if (SUCCEEDED(hr)) hr = sink->Close();
    if (SUCCEEDED(hr)) runs.push_back({path, x, y});
    return hr;
  }
  HRESULT STDMETHODCALLTYPE IsPixelSnappingDisabled(void*, BOOL* v) override {
    *v = TRUE;
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE GetCurrentTransform(void*, DWRITE_MATRIX* m) override {
    *m = {1, 0, 0, 1, 0, 0};
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE GetPixelsPerDip(void*, FLOAT* v) override {
    *v = 1;
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE DrawUnderline(void*, FLOAT, FLOAT,
      const DWRITE_UNDERLINE*, IUnknown*) override { return S_OK; }
  HRESULT STDMETHODCALLTYPE DrawStrikethrough(void*, FLOAT, FLOAT,
      const DWRITE_STRIKETHROUGH*, IUnknown*) override { return S_OK; }
  HRESULT STDMETHODCALLTYPE DrawInlineObject(void* ctx, FLOAT x, FLOAT y,
      IDWriteInlineObject* object, BOOL sideways, BOOL rtl, IUnknown* effect) override {
    return object->Draw(ctx, this, x, y, sideways, rtl, effect);
  }
};

struct CachedLine {
  std::wstring text;
  float width = 0, height = 0, size = 0, em = 0;
  ComPtr<IDWriteTextLayout> layout;
  ComPtr<Outlines> outlines;
};
}  // namespace

struct LyricRenderer::Impl {
  ComPtr<IDWriteFactory> write;
  ComPtr<ID2D1Factory> factory;
  ComPtr<ID2D1DCRenderTarget> target;
  ComPtr<ID2D1SolidColorBrush> brush;
  ComPtr<ID2D1StrokeStyle> stroke;
  ComPtr<IDWriteFontCollection1> fonts;
  std::wstring requested_directory, requested_path, requested_family;
  std::wstring resolved_family;
  CachedLine lines[2];
  int dpi = 96;

  Impl() {
    DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory),
                        reinterpret_cast<IUnknown**>(write.GetAddressOf()));
    if (SUCCEEDED(D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED,
                                   factory.GetAddressOf()))) {
      auto style = D2D1::StrokeStyleProperties();
      style.lineJoin = D2D1_LINE_JOIN_ROUND;
      factory->CreateStrokeStyle(style, nullptr, 0, &stroke);
    }
  }

  bool Prepare(CachedLine& line, const std::wstring& text, float w, float h,
               float size, bool bold) {
    if (line.outlines && line.text == text && line.width == w &&
        line.height == h && line.size == size) return true;
    line = {};
    ComPtr<IDWriteTextFormat> format;
    if (FAILED(write->CreateTextFormat(
        fonts ? resolved_family.c_str() : L"Microsoft YaHei UI", fonts.Get(),
        bold ? DWRITE_FONT_WEIGHT_BOLD : DWRITE_FONT_WEIGHT_NORMAL,
        DWRITE_FONT_STYLE_NORMAL, DWRITE_FONT_STRETCH_NORMAL, size, L"zh-CN",
        &format))) return false;
    format->SetWordWrapping(DWRITE_WORD_WRAPPING_NO_WRAP);
    format->SetTextAlignment(DWRITE_TEXT_ALIGNMENT_CENTER);
    format->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_CENTER);
    const auto length = static_cast<UINT32>(text.size());
    if (FAILED(write->CreateTextLayout(text.data(), length, format.Get(),
                                       w, h, &line.layout))) return false;
    DWRITE_TEXT_METRICS metrics{};
    if (FAILED(line.layout->GetMetrics(&metrics))) return false;
    const float fit = std::min({1.0f, (w - 6) / std::max(1.f, metrics.width),
                                (h - 4) / std::max(1.f, metrics.height)});
    line.em = std::max(13.f, size * fit);
    line.layout->SetFontSize(line.em, {0, length});
    if (size * fit < 13.f) {
      ComPtr<IDWriteInlineObject> ellipsis;
      DWRITE_TRIMMING trim{DWRITE_TRIMMING_GRANULARITY_CHARACTER, 0, 0};
      if (SUCCEEDED(write->CreateEllipsisTrimmingSign(line.layout.Get(), &ellipsis)))
        line.layout->SetTrimming(&trim, ellipsis.Get());
    }
    auto outlines = Microsoft::WRL::Make<Outlines>();
    if (!outlines) return false;
    outlines->factory = factory.Get();
    if (FAILED(line.layout->Draw(nullptr, outlines.Get(), 0, 0))) return false;
    line.outlines = outlines;
    line.text = text;
    line.width = w;
    line.height = h;
    line.size = size;
    return true;
  }
};

LyricRenderer::LyricRenderer() : impl_(std::make_unique<Impl>()) {}
LyricRenderer::~LyricRenderer() = default;

void LyricRenderer::SetFont(std::wstring directory, std::wstring path,
                            std::wstring family) {
  auto& p = *impl_;
  if (p.requested_directory == directory && p.requested_path == path &&
      p.requested_family == family) {
    return;
  }
  p.requested_directory = directory;
  p.requested_path = path;
  p.requested_family = family;
  p.resolved_family.clear();
  p.fonts.Reset();
  for (auto& line : p.lines) line = {};
  if (!p.write || (path.empty() && directory.empty())) return;
  std::replace(directory.begin(), directory.end(), L'/', L'\\');
  std::replace(path.begin(), path.end(), L'/', L'\\');
  ComPtr<IDWriteFactory5> factory;
  ComPtr<IDWriteFontSetBuilder1> builder;
  if (FAILED(p.write.As(&factory)) ||
      FAILED(factory->CreateFontSetBuilder(&builder))) {
    return;
  }
  auto add_file = [&](const std::wstring& file_path) {
    if (file_path.empty()) return false;
    ComPtr<IDWriteFontFile> file;
    if (FAILED(factory->CreateFontFileReference(file_path.c_str(), nullptr,
                                                &file))) {
      return false;
    }
    return SUCCEEDED(builder->AddFontFile(file.Get()));
  };
  bool added = false;
  if (!path.empty()) {
    added = add_file(path);
  }
  if (!directory.empty()) {
    const std::wstring sep =
        (!directory.empty() && directory.back() == L'\\') ? L"" : L"\\";
    added = add_file(directory + sep + L"SourceHanSansCN-VF.ttf") || added;
    added = add_file(directory + sep + L"Inter-VF.ttf") || added;
  }
  if (!added) return;
  ComPtr<IDWriteFontSet> set;
  ComPtr<IDWriteFontCollection1> fonts;
  if (FAILED(builder->CreateFontSet(&set)) ||
      FAILED(factory->CreateFontCollectionFromFontSet(set.Get(), &fonts))) {
    return;
  }
  const std::wstring desired =
      !family.empty() ? family : L"Source Han Sans CN VF";
  UINT32 index = 0;
  BOOL found = FALSE;
  if (SUCCEEDED(fonts->FindFamilyName(desired.c_str(), &index, &found)) &&
      found) {
    p.resolved_family = desired;
    p.fonts = fonts;
    return;
  }
  ComPtr<IDWriteFontFamily> first;
  ComPtr<IDWriteLocalizedStrings> names;
  UINT32 length = 0;
  if (FAILED(fonts->GetFontFamily(0, &first)) ||
      FAILED(first->GetFamilyNames(&names)) ||
      FAILED(names->GetStringLength(0, &length))) {
    return;
  }
  std::vector<wchar_t> name(length + 1);
  if (FAILED(names->GetString(0, name.data(), length + 1))) return;
  p.resolved_family = name.data();
  p.fonts = fonts;
}

bool LyricRenderer::Begin(HDC dc, const RECT& bounds, int dpi) {
  auto& p = *impl_;
  if (!p.write || !p.factory) return false;
  if (!p.target) {
    auto props = D2D1::RenderTargetProperties(D2D1_RENDER_TARGET_TYPE_SOFTWARE,
        D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM,
                          D2D1_ALPHA_MODE_PREMULTIPLIED), 96, 96);
    if (FAILED(p.factory->CreateDCRenderTarget(&props, &p.target))) return false;
  }
  if (!p.brush && FAILED(p.target->CreateSolidColorBrush(
          D2D1::ColorF(0u), &p.brush))) return false;
  if (FAILED(p.target->BindDC(dc, &bounds))) return false;
  p.dpi = dpi > 0 ? dpi : GetDeviceCaps(dc, LOGPIXELSY);
  p.target->BeginDraw();
  p.target->Clear(D2D1::ColorF(0u, 0.f));
  return true;
}

bool LyricRenderer::End() {
  if (SUCCEEDED(impl_->target->EndDraw())) return true;
  impl_->brush.Reset();
  impl_->target.Reset();
  return false;
}

void LyricRenderer::Line(const std::wstring& text, RECT rect, int size, bool bold,
                         int start, int end, int fill, const DesktopLyricVisual& v) {
  if (text.empty()) return;
  auto& p = *impl_;
  auto& line = p.lines[bold ? 0 : 1];
  const float width = static_cast<float>(rect.right - rect.left);
  const float height = static_cast<float>(rect.bottom - rect.top);
  if (width <= 0.f || height <= 0.f) return;
  const float pixels = static_cast<float>(MulDiv(size, p.dpi, 72)) * v.zoom / 1000.f;
  if (!p.Prepare(line, text, width, height, pixels, bold)) return;
  const int clamped_fill = fill < 0 ? -1 : std::clamp(fill, 0, 1000);
  const float top = static_cast<float>(rect.top + MulDiv(v.offset, p.dpi, 96));
  const float left = static_cast<float>(rect.left);
  const auto target = p.target.Get();
  auto brush = p.brush.Get();
  const float outline = std::clamp(line.em * .066f, 1.4f, 3.5f);
  auto draw = [&](float x0, float x1, bool active, bool lit, int rgb) {
    x0 = std::clamp(std::round(x0), 0.f, width);
    x1 = std::clamp(std::round(x1), 0.f, width);
    if (x1 <= x0) return;
    target->PushAxisAlignedClip(
        D2D1::RectF(left + x0, std::max(0.f, top - height), left + x1,
                    top + 2.f * height),
        D2D1_ANTIALIAS_MODE_ALIASED);
    const float scale = active ? v.scale / 1000.f : 1.f;
    const float lift = active ? line.em * v.lift / 1000.f : 0.f;
    const int fog =
        v.blur +
        (v.mist && !lit
             ? (active ? 2 - std::max(0, clamped_fill) / 500 : 2)
             : 0);
    for (const auto& run : line.outlines->runs) {
      target->SetTransform(D2D1::Matrix3x2F(1, 0, 0, scale, left + run.x,
          top + height * .5f + (run.y - height * .5f) * scale - lift));
      auto color = [&](int value, float opacity) {
        brush->SetColor(D2D1::ColorF(value,
            std::clamp(opacity * v.alpha / 1000.f, 0.f, 1.f)));
      };
      auto stroke = [&](int value, float opacity, float thickness) {
        color(value, opacity);
        target->DrawGeometry(run.path.Get(), brush, thickness, p.stroke.Get());
      };
      if (active && v.glow > 0) {
        stroke(v.edge, v.glow / 5000.f, outline + 5);
        stroke(v.edge, v.glow / 3000.f, outline + 2);
      }
      stroke(0x101526, .23f, outline + 1.6f);
      stroke(0x101526, .76f, outline);
      if (fog > 0) stroke(rgb, .30f, 2.f * fog);
      color(rgb, 1.f - fog * .08f);
      target->FillGeometry(run.path.Get(), brush);
    }
    target->SetTransform(D2D1::Matrix3x2F::Identity());
    target->PopAxisAlignedClip();
  };
  const int base = bold ? 0xffffff : 0xd2d9e4;
  auto position = [&](UINT32 index, BOOL trailing) {
    FLOAT x = 0, y = 0;
    DWRITE_HIT_TEST_METRICS hit{};
    line.layout->HitTestTextPosition(index, trailing, &x, &y, &hit);
    return x;
  };
  if (clamped_fill < 0 || start < 0 || end <= start ||
      end > static_cast<int>(text.size())) {
    draw(0, width, false, false, base);
    return;
  }
  const float a = position(start, FALSE);
  const float b = position(end - 1, TRUE);
  const float from = std::min(a, b), to = std::max(a, b);
  const float edge = from + (to - from) * clamped_fill / 1000.f;
  const float band = std::min({4.f, edge - from, to - edge});
  draw(0, from, false, true, v.accent);
  draw(from, edge - band, true, true, v.accent);
  draw(edge - band, edge, true, true, v.edge);
  draw(edge, to, true, false, base);
  draw(to, width, false, false, base);
}
