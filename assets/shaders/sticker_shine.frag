#version 460 core

// Glitter on a sticker and the plastic coating over it, lit by the same lamp.
// Distances to the edge are in sticker units, where the box of a sticker
// measures 334. Glitter is in board units: flakes don't grow with the sticker.

#include <flutter/runtime_effect.glsl>

precision highp float;

uniform vec2 uSize;
// Toward the lamp, as seen from the sticker however it is turned.
uniform vec2 uLight;
// How far inside the outline the glint runs.
uniform float uInset;
// Where the passing reflection is, and how visible.
uniform float uGlarePosition;
uniform float uGlareOpacity;
// Side of the sticker's box and size of a screen pixel, in board units.
uniform float uSide;
uniform float uPixel;
// Where the sticker is on the screen, as seen from it, in board units.
uniform vec2 uPlace;
// Different for each sticker, so their flakes aren't in the same places.
uniform float uSeed;
// 0 without glitter, 1 gold, 2 silver, 3 pink and 4 blue.
uniform float uGlitter;
// 0 without coating, 1 glossy and 2 matte.
uniform float uShine;
// Red and green: direction to the nearest edge. Blue: distance to it.
uniform sampler2D uSurface;

out vec4 fragColor;

// Keep in sync with sticker_surface.dart.
const float kResolution = 192.0;
const float kMaxDepth = 64.0;
const float kBorder = 13.0;

// Samplers don't interpolate on every platform.
vec3 surfaceAt(vec2 uv) {
  vec2 position = uv * kResolution - 0.5;
  vec2 corner = floor(position);
  vec2 part = position - corner;
  vec2 first = (corner + 0.5) / kResolution;
  float next = 1.0 / kResolution;
  return mix(
      mix(texture(uSurface, first).rgb,
          texture(uSurface, first + vec2(next, 0.0)).rgb, part.x),
      mix(texture(uSurface, first + vec2(0.0, next)).rgb,
          texture(uSurface, first + vec2(next, next)).rgb, part.x),
      part.y);
}

vec3 random(vec2 cell) {
  vec3 p = fract(vec3(cell.xyx) * vec3(0.1031, 0.1030, 0.0973));
  p += dot(p, p.yxz + 33.33);
  return fract((p.xxy + p.yzz) * p.zyx);
}

// How much a flake flashes. Each one leans its own way, so it catches the lamp
// at different moments as the sticker turns or moves.
float flash(vec3 flake, vec2 tilt, float sharpness) {
  vec2 lean = flake.xy * 2.0 - 1.0;
  return pow(0.5 + 0.5 * cos(6.2832 * (dot(lean, tilt) + flake.z)), sharpness);
}

const vec3 kWhiteGold = vec3(1.0, 0.97, 0.88);
const vec3 kChampagne = vec3(0.98, 0.86, 0.6);
const vec3 kGold = vec3(0.93, 0.71, 0.32);

const vec3 kWhiteSilver = vec3(1.0);
const vec3 kSilver = vec3(0.88, 0.89, 0.91);
const vec3 kSteel = vec3(0.66, 0.68, 0.72);

const vec3 kWhitePink = vec3(1.0, 0.9, 0.93);
const vec3 kPink = vec3(1.0, 0.65, 0.76);
const vec3 kRose = vec3(0.95, 0.36, 0.55);

const vec3 kWhiteBlue = vec3(0.88, 0.96, 1.0);
const vec3 kSky = vec3(0.56, 0.83, 1.0);
const vec3 kBlue = vec3(0.28, 0.6, 0.95);

// One of the four colors of glitter.
vec3 pick(vec3 gold, vec3 silver, vec3 pink, vec3 blue) {
  vec3 color = mix(gold, silver, step(1.5, uGlitter));
  color = mix(color, pink, step(2.5, uGlitter));
  return mix(color, blue, step(3.5, uGlitter));
}

// From the lightest to the deepest tone of the glitter as tone goes from 0 to 1.
vec3 flakeColor(float tone) {
  vec3 light = pick(kWhiteGold, kWhiteSilver, kWhitePink, kWhiteBlue);
  vec3 medium = pick(kChampagne, kSilver, kPink, kSky);
  vec3 deep = pick(kGold, kSteel, kRose, kBlue);
  return mix(mix(light, medium, smoothstep(0.0, 0.5, tone)), deep,
             smoothstep(0.5, 1.0, tone));
}

vec2 turn(vec2 point, float angle) {
  float c = cos(angle);
  float s = sin(angle);
  return vec2(point.x * c - point.y * s, point.x * s + point.y * c);
}

// Flakes of one size as premultiplied color. There is at most one in each cell,
// and it never leaves it, so only the cell of each pixel has to be looked at.
// Empty cells and turned layers keep the cells from showing as a pattern.
vec4 flakes(vec2 point, float cellSize, float amount, float layer, vec2 tilt,
            float lit) {
  vec2 turned = turn(point, layer);
  vec2 cell = floor(turned / cellSize);
  vec3 place = random(cell + layer * 17.0 + uSeed);
  vec3 flake = random(cell + layer * 31.0 + uSeed + 71.0);
  if (fract(place.z * 7.31) > amount) return vec4(0.0);
  float radius = cellSize * (0.13 + 0.14 * place.z);
  vec2 center = (cell + 0.5) * cellSize +
                (place.xy - 0.5) * (cellSize - 2.0 * radius);
  // A flake smaller than a pixel is a dimmer pixel.
  float soft = max(uPixel, 0.25);
  float shape = 1.0 - smoothstep(radius - soft * 0.5, radius + soft * 0.5,
                                 length(turned - center));
  float bright = min(flash(flake, tilt, 14.0) * lit, 1.0);
  // Unrelated to when it flashes, or the ones that do would all look alike.
  vec3 color = flakeColor(fract(place.x * 5.3 + place.y * 3.1));
  color = mix(color, vec3(1.0), bright * 0.12);
  float alpha = shape * min(0.07 + 1.3 * bright, 1.0);
  return vec4(color * alpha, alpha);
}

// A few flakes flash so much that they show rays.
float stars(vec2 point, vec2 tilt, float lit) {
  const float kCell = 30.0;
  const float kReach = 11.0;
  vec2 cell = floor(point / kCell);
  vec3 place = random(cell + uSeed + 211.0);
  vec3 flake = random(cell + uSeed + 307.0);
  vec2 offset = abs(point - (cell + 0.5) * kCell -
                    (place.xy - 0.5) * (kCell - 2.0 * kReach));
  float bright = min(flash(flake, tilt * 0.7, 10.0) * lit, 1.0);
  float reach = kReach * (0.45 + 0.55 * place.z) * bright + 0.001;
  vec2 ray = max(1.0 - offset / reach, 0.0);
  // Rays get thinner toward their tips.
  vec2 width = (0.9 + uPixel * 0.5) * ray * ray + 0.001;
  float rays = max(ray.x * (1.0 - smoothstep(width.x * 0.4, width.x, offset.y)),
                   ray.y * (1.0 - smoothstep(width.y * 0.4, width.y, offset.x)));
  float halo = 1.0 - smoothstep(0.0, reach * 0.55, length(offset));
  return min(rays * 2.2 + halo * halo * 0.6, 1.0) *
         smoothstep(0.12, 0.5, bright);
}

void main() {
  vec2 uv = FlutterFragCoord().xy / uSize;
  vec3 surface = surfaceAt(uv);
  vec2 outward = surface.rg * 2.0 - 1.0;
  float depth = surface.b * kMaxDepth;
  float inside = smoothstep(0.5, 2.5, depth);
  // 1 where the edge faces the lamp and -1 where it faces away.
  float facing = dot(outward, uLight);

  // A crisp glint parallel to the outline that thins out at its ends.
  float width = 4.5 * smoothstep(0.4, 0.95, facing);
  float glint = 1.0 - smoothstep(width - 1.0, width + 1.0,
                                 abs(depth - uInset - 4.5));
  glint *= smoothstep(0.4, 1.5, width);

  // A soft glow around it.
  float glow = max(facing, 0.0) * (1.0 - smoothstep(kBorder, 48.0, depth));

  // The reflection bends at the edges, where the coating curves down.
  float curve = 1.0 - smoothstep(0.0, 34.0, depth);
  float along = dot(uv - 0.5, uLight) + facing * curve * 0.12;
  float distance = abs(along - uGlarePosition);
  float second = abs(along - uGlarePosition - 0.17);
  float glare = (1.0 - smoothstep(0.06, 0.1, distance)) +
                0.7 * (1.0 - smoothstep(0.015, 0.04, second));

  float coated = step(0.5, uShine);
  float matte = step(1.5, uShine);
  float glossyLight = max(max(glint * 0.82, glow * 0.26),
                          glare * 0.42 * uGlareOpacity);
  float shade = max(-facing, 0.0) * (1.0 - smoothstep(1.0, 20.0, depth)) * 0.2;

  // A matte coating scatters the light: the same lamp, without sharp edges.
  float haze = smoothstep(-0.35, 0.45, dot(uv - 0.5, uLight));
  float softGlow = max(facing, 0.0) * (1.0 - smoothstep(4.0, 64.0, depth));
  float softGlare = 1.0 - smoothstep(0.0, 0.3, distance);
  float matteLight = 0.05 + haze * 0.17 + softGlow * 0.2 +
                     softGlare * softGlare * 0.22 * uGlareOpacity;
  float matteShade = max(-facing, 0.0) * (1.0 - smoothstep(0.0, 34.0, depth)) *
                     0.15;

  float light = mix(glossyLight, matteLight, matte) * inside * coated;
  shade = mix(shade, matteShade, matte) * inside * coated;

  // Flakes shine more where the coating does, and the passing reflection
  // lights up the ones under it.
  vec2 point = (uv - 0.5) * uSide;
  vec2 tilt = uLight * 2.2 + uPlace / 70.0 + outward * curve * 0.9;
  float lit = 0.75 + glow * 0.9 + glint * 0.5 -
              max(-facing, 0.0) * curve * 0.35 + glare * uGlareOpacity * 2.0;
  vec4 fine = flakes(point, 2.7, 0.85, 0.5, tilt, lit);
  vec4 medium = flakes(point, 4.1, 0.6, 1.13, tilt * 1.2, lit);
  vec4 large = flakes(point, 7.3, 0.2, 2.2, tilt * 0.8, lit);
  vec4 result = medium + fine * (1.0 - medium.a);
  result = large + result * (1.0 - large.a);
  float star = stars(point, tilt, lit);
  vec3 starColor = flakeColor(0.0);
  result = vec4(starColor * star, star) + result * (1.0 - star);
  result *= inside * step(0.5, uGlitter);

  // The coating goes on top, but flakes that flash are seen through it.
  result = vec4(result.rgb * (1.0 - shade), result.a + shade * (1.0 - result.a));
  light *= 1.0 - 0.85 * smoothstep(0.15, 0.6, result.a) * (1.0 - shade);
  fragColor = vec4(vec3(light), light) + result * (1.0 - light);
}
