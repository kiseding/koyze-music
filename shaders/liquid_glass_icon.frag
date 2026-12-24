// 图标本体液态玻璃（播放 / 暂停 / 上一首 / 下一首）。
//
// 与 liquid_glass.frag 同一套折射光学（iyinchao/liquid-glass-studio 模型）：
// 区别是玻璃形状不是圆角矩形底板，而是图标符号轮廓本身的 SDF——
// 三角形、双竖条、三角+竖条本身就是一块有厚度的凸面玻璃。
//   · 轮廓之外只叠加柔和投影，背景像素原样透回（不生成任何圆形/胶囊底托）；
//   · 轮廓之内有斯涅尔弯折、RGB 色散、微凸透镜放大、菲涅尔边缘与顶左/右下双向高光。
//
// uniform 布局（必须与 Dart 端写入顺序一致）：
// 0,1   uSize        输入纹理尺寸（物理像素，引擎填写）
// 2,3   uBoxSize     滤镜窗口尺寸（物理像素）
// 4     uDpr         设备像素比
// 5     uIconType    0=播放三角, 1=暂停双条, 2=下一首, 3=上一首
// 6     uGlyphRadius 图标半高（逻辑像素）
// 7     uThickness   边缘弯折厚度（逻辑像素）
// 8     uRefraction  折射强度
// 9     uDispersion  色散强度
// 10    uGlare       高光强度
// 11    uTintStrength 玻璃体染色强度
// 12    uOpacity     整体光学强度（0-1，禁用时降低）
// 13,14 uOrigin      窗口左上角在输入纹理中的坐标（物理像素）
// 15..17 uTintColor  玻璃色调 RGB
// 18    uDark        1=深色背景，0=浅色背景

#version 460 core
#include <flutter/runtime_effect.glsl>

precision highp float;

uniform vec2 uSize;
uniform vec2 uBoxSize;
uniform float uDpr;
uniform float uIconType;
uniform float uGlyphRadius;
uniform float uThickness;
uniform float uRefraction;
uniform float uDispersion;
uniform float uGlare;
uniform float uTintStrength;
uniform float uOpacity;
uniform vec2 uOrigin;
uniform vec3 uTintColor;
uniform float uDark;

uniform sampler2D uTexture;

out vec4 fragColor;

const float N_R = 1.0 - 0.025;
const float N_G = 1.0;
const float N_B = 1.0 + 0.025;

vec4 sampleBg(vec2 uv) {
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif
  return texture(uTexture, uv);
}

// 圆角矩形有符号距离（q 单位，内部为负）。
float sdRoundBox(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - b + r;
  return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

// 任意三角形精确有符号距离（Inigo Quilez）。
float sdTriangle(vec2 p, vec2 p0, vec2 p1, vec2 p2) {
  vec2 e0 = p1 - p0;
  vec2 e1 = p2 - p1;
  vec2 e2 = p0 - p2;
  vec2 v0 = p - p0;
  vec2 v1 = p - p1;
  vec2 v2 = p - p2;
  vec2 pq0 = v0 - e0 * clamp(dot(v0, e0) / dot(e0, e0), 0.0, 1.0);
  vec2 pq1 = v1 - e1 * clamp(dot(v1, e1) / dot(e1, e1), 0.0, 1.0);
  vec2 pq2 = v2 - e2 * clamp(dot(v2, e2) / dot(e2, e2), 0.0, 1.0);
  float s = sign(e0.x * e2.y - e0.y * e2.x);
  vec2 d = min(
    min(
      vec2(dot(pq0, pq0), s * (v0.x * e0.y - v0.y * e0.x)),
      vec2(dot(pq1, pq1), s * (v1.x * e1.y - v1.y * e1.x))
    ),
    vec2(dot(pq2, pq2), s * (v2.x * e2.y - v2.y * e2.x))
  );
  return -sqrt(max(d.x, 0.0)) * sign(d.y);
}

// 下一首轮廓：左三角 + 右竖条（q 空间，真距离单位）。
float nextUnits(vec2 q) {
  float tri = sdTriangle(
        q,
        vec2(-0.88, -0.64),
        vec2(0.02, 0.0),
        vec2(-0.88, 0.64)
      ) - 0.13;
  float bar = sdRoundBox(q - vec2(0.62, 0.0), vec2(0.13, 0.66), 0.08);
  return min(tri, bar);
}

float iconUnits(vec2 q, float iconType) {
  if (iconType < 0.5) {
    return sdTriangle(
          q,
          vec2(-0.60, -0.80),
          vec2(0.88, 0.0),
          vec2(-0.60, 0.80)
        ) - 0.17;
  } else if (iconType < 1.5) {
    float b1 = sdRoundBox(q - vec2(-0.40, 0.0), vec2(0.23, 0.85), 0.13);
    float b2 = sdRoundBox(q - vec2(0.40, 0.0), vec2(0.23, 0.85), 0.13);
    return min(b1, b2);
  } else if (iconType < 2.5) {
    return nextUnits(q);
  } else {
    q.x = -q.x;
    return nextUnits(q);
  }
}

// 输入相对图标中心的物理像素，返回逻辑像素单位的图标 SDF（内部为负）。
float iconSdfLogical(vec2 pPx) {
  float r0Px = max(uGlyphRadius * uDpr, 1.0);
  vec2 q = pPx / r0Px;
  return iconUnits(q, uIconType) * uGlyphRadius;
}

vec3 unpremul(vec4 c, vec3 fallback) {
  return c.a > 0.001 ? c.rgb / c.a : fallback;
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
  vec2 uv = frag / uSize;
  vec2 localPx = frag - uOrigin - uBoxSize * 0.5;

  // 所有纹理采样统一在顶层无条件执行，避免分支内隐式导数问题。
  float sdLogical = iconSdfLogical(localPx);
  float thickness = max(min(uThickness, uGlyphRadius * 0.55), 0.8);
  float depth = -sdLogical;
  float rimRatio = clamp(1.0 - max(depth, 0.0) / thickness, 0.0, 1.0);
  float bend = rimRatio * rimRatio;

  vec2 eps = vec2(max(uDpr * 0.75, 0.5), 0.0);
  vec2 grad = vec2(
    iconSdfLogical(localPx + eps.xy) - iconSdfLogical(localPx - eps.xy),
    iconSdfLogical(localPx + eps.yx) - iconSdfLogical(localPx - eps.yx)
  );
  vec2 normal = length(grad) > 0.00001 ? normalize(grad) : vec2(0.0, -1.0);

  // 折射位移 + 微凸透镜放大（内部采样点向图标中心收拢，产生轻微放大感）。
  vec2 refractLogical = -normal * bend * uRefraction * 6.5;
  vec2 centerFrag = uOrigin + uBoxSize * 0.5;
  vec2 magnifiedFrag = mix(centerFrag, frag, 0.90);
  vec2 refractUv = refractLogical * uDpr / uSize;
  vec2 baseUv = magnifiedFrag / uSize;

  vec4 bg = sampleBg(uv);
  vec4 rTap = sampleBg(baseUv + refractUv * (1.0 - (N_R - 1.0) * uDispersion));
  vec4 gTap = sampleBg(baseUv + refractUv * (1.0 - (N_G - 1.0) * uDispersion));
  vec4 bTap = sampleBg(baseUv + refractUv * (1.0 - (N_B - 1.0) * uDispersion));

  // 轮廓下方柔和投影（光源在上方，阴影向下偏 1.8 逻辑像素）。
  float sdShadow = iconSdfLogical(localPx - vec2(0.0, 1.8 * uDpr));
  float shadowSpread = exp(-max(sdShadow, 0.0) / 2.5);
  float shadowAmt = (sdShadow > -0.5 ? 1.0 : 0.0) * shadowSpread *
      (uDark > 0.5 ? 0.50 : 0.30) * uOpacity;

  // 玻璃体颜色：折射背景 + 玻璃染色 + 少量内亮度提升。
  vec3 bgStraight = unpremul(bg, uTintColor);
  vec3 refractedRgb = vec3(
    unpremul(rTap, bgStraight).r,
    unpremul(gTap, bgStraight).g,
    unpremul(bTap, bgStraight).b
  );
  float tintAmt = uTintStrength * uOpacity;
  vec3 col = mix(refractedRgb, uTintColor, tintAmt) + vec3(0.06) * uOpacity;

  // 斜向光泽带：让整块符号像抛光玻璃一样有一道掠射反光。
  vec2 q = (localPx / uDpr) / max(uGlyphRadius, 1.0);
  float sheen = smoothstep(0.24, 0.0, abs(q.x * 0.52 + q.y * 0.85 + 0.30)) *
      0.10 * uOpacity;

  // 边缘菲涅尔亮线 + 左上主光高光 + 右下反射光（玻璃厚度的特征）。
  float fres = exp(-max(depth, 0.0) / 1.9);
  float rimBand = exp(-max(depth, 0.0) / (thickness * 0.55));
  vec2 keyDir = normalize(vec2(-0.62, -0.78));
  float key = max(dot(normal, keyDir), 0.0);
  float bounce = max(dot(normal, -keyDir), 0.0);
  float keySpec = pow(key, 2.4) * rimBand * uGlare * uOpacity;
  float bounceSpec = pow(bounce, 2.2) * exp(-max(depth, 0.0) / 3.2) *
      uGlare * 0.55 * uOpacity;
  float edgeShade = pow(bounce, 1.5) * rimBand * 0.10 * uOpacity;

  col = mix(col, vec3(0.0), edgeShade);
  float highlight = clamp(fres * 0.20 + keySpec * 0.48 + bounceSpec * 0.62 + sheen, 0.0, 0.62);
  col = mix(col, vec3(1.0), highlight);

  // 整体强度（禁用态降低玻璃存在感，并透出更多背景）。
  vec3 finalInside = mix(bgStraight, col, clamp(uOpacity, 0.0, 1.0));
  float coverage = 1.0 - smoothstep(-0.75, 0.75, sdLogical);

  vec3 outsidePremul = bg.rgb * (1.0 - shadowAmt);
  vec3 insidePremul = clamp(finalInside, 0.0, 1.0) * bg.a;
  fragColor = vec4(mix(outsidePremul, insidePremul, coverage), bg.a);
}
