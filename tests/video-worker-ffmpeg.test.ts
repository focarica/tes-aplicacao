// @vitest-environment node
import { execFileSync } from "node:child_process";
import { mkdtempSync, rmSync, statSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterAll, describe, expect, it } from "vitest";
import {
  DEFAULT_PRESETS,
  createFfmpegTranscoder,
  outputSize,
  parseProbe,
  parseRenditionPresets,
  planRenditions,
  renditionArgs,
  thumbnailArgs,
  type ProbeResult,
} from "../src/worker/ffmpeg";

const landscape: ProbeResult = { width: 1920, height: 1080, durationSeconds: 30, hasAudio: true };
const portrait: ProbeResult = { width: 1080, height: 1920, durationSeconds: 30, hasAudio: false };

describe("rendition plan", () => {
  it("keeps only qualities up to the original", () => {
    expect(planRenditions(landscape, DEFAULT_PRESETS).map((p) => p.quality)).toEqual(["720p", "480p"]);
    expect(planRenditions({ ...landscape, width: 1066, height: 600 }, DEFAULT_PRESETS).map((p) => p.quality)).toEqual(["480p"]);
    expect(planRenditions({ ...landscape, width: 640, height: 360 }, DEFAULT_PRESETS)).toEqual([]);
  });

  it("uses the shorter side for portrait videos", () => {
    expect(planRenditions(portrait, DEFAULT_PRESETS).map((p) => p.quality)).toEqual(["720p", "480p"]);
    expect(outputSize(portrait, { quality: "720p", height: 720 })).toEqual({ width: 720, height: 1280 });
    expect(outputSize(landscape, { quality: "480p", height: 480 })).toEqual({ width: 854, height: 480 });
  });

  it("reads the qualities from the environment", () => {
    expect(parseRenditionPresets("480, 720 ,720")).toEqual([
      { quality: "720p", height: 720 },
      { quality: "480p", height: 480 },
    ]);
    expect(parseRenditionPresets(undefined)).toBe(DEFAULT_PRESETS);
    expect(parseRenditionPresets("abc,99999")).toBe(DEFAULT_PRESETS);
  });
});

describe("ffmpeg arguments", () => {
  it("scales landscape videos by height and keeps the audio", () => {
    const args = renditionArgs("in.mp4", "out.mp4", landscape, { quality: "720p", height: 720 });
    expect(args).toEqual(expect.arrayContaining(["-vf", "scale=-2:720", "-c:a", "aac", "-movflags", "+faststart"]));
    expect(args.at(-1)).toBe("out.mp4");
  });

  it("scales portrait videos by width and drops missing audio", () => {
    const args = renditionArgs("in.mp4", "out.mp4", portrait, { quality: "480p", height: 480 });
    expect(args).toEqual(expect.arrayContaining(["-vf", "scale=480:-2", "-an"]));
  });

  it("takes the thumbnail within the first second, even for short videos", () => {
    expect(thumbnailArgs("in.mp4", "t.jpg", landscape)).toEqual(expect.arrayContaining(["-ss", "1.00", "-frames:v", "1"]));
    expect(thumbnailArgs("in.mp4", "t.jpg", { ...landscape, durationSeconds: 0.6 })).toEqual(expect.arrayContaining(["-ss", "0.30"]));
  });
});

describe("ffprobe output", () => {
  it("reads dimensions, duration and audio", () => {
    const json = JSON.stringify({
      streams: [{ codec_type: "video", width: 1280, height: 720 }, { codec_type: "audio" }],
      format: { duration: "12.5" },
    });
    expect(parseProbe(json)).toEqual({ width: 1280, height: 720, durationSeconds: 12.5, hasAudio: true });
  });

  it("swaps dimensions of rotated phone videos", () => {
    const json = JSON.stringify({
      streams: [{ codec_type: "video", width: 1920, height: 1080, side_data_list: [{ rotation: -90 }] }],
      format: { duration: "3" },
    });
    expect(parseProbe(json)).toMatchObject({ width: 1080, height: 1920, hasAudio: false });
  });

  it("rejects files without a video stream", () => {
    const json = JSON.stringify({ streams: [{ codec_type: "audio" }], format: {} });
    expect(() => parseProbe(json)).toThrow(expect.objectContaining({ name: "NotAVideoError" }));
  });
});

const FFMPEG = process.env.FFMPEG_PATH ?? "ffmpeg";
const FFPROBE = process.env.FFPROBE_PATH ?? "ffprobe";

/** O teste real precisa do codificador libx264 (presente no ffmpeg do Ubuntu, ausente em builds "free"). */
function hasFfmpegWithX264() {
  try {
    execFileSync(FFPROBE, ["-version"], { stdio: "ignore" });
    return execFileSync(FFMPEG, ["-hide_banner", "-encoders"]).toString().includes("libx264");
  } catch {
    return false;
  }
}

describe.skipIf(!hasFfmpegWithX264())("ffmpeg integration", () => {
  const dir = mkdtempSync(join(tmpdir(), "tes-video-test-"));
  afterAll(() => rmSync(dir, { recursive: true, force: true }));

  it("probes, transcodes and extracts a thumbnail from a real video", async () => {
    const input = join(dir, "source.mp4");
    execFileSync(FFMPEG, [
      "-hide_banner", "-loglevel", "error", "-y",
      "-f", "lavfi", "-i", "testsrc=duration=2:size=1280x720:rate=24",
      "-f", "lavfi", "-i", "sine=frequency=440:duration=2",
      "-shortest", "-c:v", "libx264", "-c:a", "aac", input,
    ]);
    const transcoder = createFfmpegTranscoder({ ffmpeg: FFMPEG, ffprobe: FFPROBE });

    const source = await transcoder.probe(input);
    expect(source).toMatchObject({ width: 1280, height: 720, hasAudio: true });

    const size = await transcoder.rendition(input, join(dir, "480p.mp4"), source, { quality: "480p", height: 480 });
    expect(size).toEqual({ width: 854, height: 480 });
    expect(await transcoder.probe(join(dir, "480p.mp4"))).toMatchObject({ height: 480, hasAudio: true });

    await transcoder.thumbnail(input, join(dir, "thumb.jpg"), source);
    expect(statSync(join(dir, "thumb.jpg")).size).toBeGreaterThan(0);
  }, 60_000);

  it("reports ffmpeg failures with the error output", async () => {
    const transcoder = createFfmpegTranscoder({ ffmpeg: FFMPEG, ffprobe: FFPROBE });
    await expect(transcoder.probe(join(dir, "missing.mp4"))).rejects.toMatchObject({ name: "TranscodeError" });
  });
});
