import CoreImage

/// Small Core Image kernels for the steps the built-in filters do not cover. Each one is optional: if a kernel cannot be
/// built on a device, the pipeline falls back to a simpler built-in path (noted at each use), never to a crash.
enum Kernels {
    /// Lens distortion: radial warp around the centre, `k` > 0 pulls the edges in (corrects barrel distortion).
    static let lens: CIWarpKernel? = CIWarpKernel(source: """
    kernel vec2 kvLens(vec2 c, float k, float norm, float zoom) {
        vec2 d = (destCoord() - c) / norm;
        float r2 = dot(d, d);
        return c + d * norm * (1.0 + k * r2) * zoom;
    }
    """)

    /// Healing: keeps the texture of the source patch and takes the low frequencies (color and light) from the
    /// pixels around the spot. `sa`/`ta` are blurred, masked copies of source and target, `b` the blurred mask, so
    /// sa/b and ta/b are averages of the surroundings only (normalised convolution).
    static let heal: CIColorKernel? = CIColorKernel(source: """
    kernel vec4 kvHeal(__sample s, __sample sa, __sample ta, __sample b) {
        float w = max(b.r, 0.0001);
        vec3 lowS = sa.rgb / w;
        vec3 lowT = ta.rgb / w;
        return vec4(max(s.rgb - lowS + lowT, vec3(0.0)), s.a);
    }
    """)

    /// Clipping warning: red where any channel is at the top, blue where every channel is at the bottom.
    static let clipping: CIColorKernel? = CIColorKernel(source: """
    kernel vec4 kvClip(__sample s) {
        float mx = max(max(s.r, s.g), s.b);
        float hi = step(0.997, mx);
        float lo = step(mx, 0.0005);
        vec4 c = mix(s, vec4(1.0, 0.18, 0.18, 1.0), hi);
        return mix(c, vec4(0.16, 0.38, 1.0, 1.0), lo);
    }
    """)

    /// Multiplies a mask by a constant (mask opacity) and optionally inverts it first.
    static let maskOpacity: CIColorKernel? = CIColorKernel(source: """
    kernel vec4 kvMaskOpacity(__sample m, float opacity, float invert) {
        float v = mix(m.r, 1.0 - m.r, invert) * opacity;
        return vec4(v, v, v, 1.0);
    }
    """)

    /// Combines a base mask with brush strokes: max with the added strokes, then min with the inverse of the erased ones.
    static let maskCombine: CIColorKernel? = CIColorKernel(source: """
    kernel vec4 kvMaskCombine(__sample base, __sample add, __sample erase) {
        float v = min(max(base.r, add.r), 1.0 - erase.r);
        return vec4(v, v, v, 1.0);
    }
    """)

    /// Chromatic aberration fix: red from one copy, green and alpha from the original, blue from another copy.
    static let channelMerge: CIColorKernel? = CIColorKernel(source: """
    kernel vec4 kvChannelMerge(__sample r, __sample g, __sample b) {
        return vec4(r.r, g.g, b.b, g.a);
    }
    """)
}
