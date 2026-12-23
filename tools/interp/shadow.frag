// The game prepends #version 120.
uniform sampler2D texture;
uniform bool alpha;
uniform bool useTexture;
uniform sampler2D terrain;
uniform vec2 maskSize;
varying vec4 color;
varying vec2 texCoord;

void main() {
    vec4 pixel = color;
    if (useTexture)
        pixel *= texture2D(texture, texCoord);
    if (alpha) {
        // Keep the original mod cutoff if the extra attachment is unavailable.
        if (pixel.a < (maskSize.x > 0.0 ? 1.0 / 255.0 : 0.25))
            discard;
    } else if (maskSize.x > 0.0) {
        pixel.a *= texture2D(terrain, gl_FragCoord.xy / maskSize).r;
    }
    gl_FragData[0] = pixel;
    // With SRC_ALPHA, ONE_MINUS_SRC_ALPHA, coverage accumulates as
    // a + previous * (1 - a), including where two terrain layers overlap.
    gl_FragData[1] = vec4(1.0, 0.0, 0.0, pixel.a);
}
