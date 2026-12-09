import { spawn } from "node:child_process";

/** Qualidade alvo; a altura vale para o lado menor do vídeo (vídeos em pé também). */
export interface RenditionPreset {
  quality: string;
  height: number;
}

export interface ProbeResult {
  /** Dimensões exibidas, já considerando a rotação gravada pelo celular. */
  width: number;
  height: number;
  durationSeconds: number;
  hasAudio: boolean;
}

export interface VideoTranscoder {
  probe(input: string): Promise<ProbeResult>;
  rendition(input: string, output: string, source: ProbeResult, preset: RenditionPreset): Promise<{ width: number; height: number }>;
  thumbnail(input: string, output: string, source: ProbeResult): Promise<void>;
}

export const DEFAULT_PRESETS: RenditionPreset[] = [
  { quality: "720p", height: 720 },
  { quality: "480p", height: 480 },
];

/** Lê `VIDEO_RENDITIONS` (ex.: "720,480"); valores inválidos caem no padrão. */
export function parseRenditionPresets(value: string | undefined): RenditionPreset[] {
  if (!value?.trim()) return DEFAULT_PRESETS;
  const heights = [...new Set(value.split(",").map((part) => Number.parseInt(part.trim(), 10)))]
    .filter((height) => Number.isInteger(height) && height >= 144 && height <= 2160)
    .sort((a, b) => b - a);
  return heights.length ? heights.map((height) => ({ quality: `${height}p`, height })) : DEFAULT_PRESETS;
}

/** Só gera qualidades menores ou iguais à original: aumentar a resolução não melhora o vídeo. */
export function planRenditions(source: ProbeResult, presets: RenditionPreset[]) {
  const shortSide = Math.min(source.width, source.height);
  return presets.filter((preset) => preset.height <= shortSide);
}

function even(value: number) {
  return Math.max(2, Math.round(value / 2) * 2);
}

/** Dimensões de saída mantendo a proporção; o lado menor fica com a altura do preset. */
export function outputSize(source: ProbeResult, preset: RenditionPreset) {
  if (source.width >= source.height) {
    return { width: even((source.width * preset.height) / source.height), height: preset.height };
  }
  return { width: preset.height, height: even((source.height * preset.height) / source.width) };
}

export function probeArgs(input: string) {
  return ["-v", "error", "-print_format", "json", "-show_streams", "-show_format", input];
}

export function renditionArgs(input: string, output: string, source: ProbeResult, preset: RenditionPreset) {
  const scale = source.width >= source.height ? `scale=-2:${preset.height}` : `scale=${preset.height}:-2`;
  return [
    "-hide_banner", "-loglevel", "error", "-y",
    "-i", input,
    "-vf", scale,
    "-c:v", "libx264", "-preset", "veryfast", "-crf", "23", "-pix_fmt", "yuv420p",
    ...(source.hasAudio ? ["-c:a", "aac", "-b:a", "128k"] : ["-an"]),
    "-movflags", "+faststart",
    output,
  ];
}

export function thumbnailArgs(input: string, output: string, source: ProbeResult) {
  const seek = Math.min(1, source.durationSeconds / 2);
  return [
    "-hide_banner", "-loglevel", "error", "-y",
    "-ss", seek.toFixed(2),
    "-i", input,
    "-frames:v", "1",
    "-vf", "scale=480:-2",
    "-q:v", "3",
    output,
  ];
}

type ProbeStream = {
  codec_type?: string;
  width?: number;
  height?: number;
  tags?: { rotate?: string };
  side_data_list?: Array<{ rotation?: number }>;
};

/** Interpreta a saída JSON do ffprobe. */
export function parseProbe(json: string): ProbeResult {
  const data = JSON.parse(json) as { streams?: ProbeStream[]; format?: { duration?: string } };
  const streams = data.streams ?? [];
  const video = streams.find((stream) => stream.codec_type === "video");
  if (!video?.width || !video.height) {
    throw Object.assign(new Error("O arquivo não tem faixa de vídeo."), { name: "NotAVideoError" });
  }
  const rotation = Math.abs(
    Number(video.side_data_list?.find((side) => side.rotation !== undefined)?.rotation ?? video.tags?.rotate ?? 0),
  ) % 180;
  const rotated = rotation === 90;
  return {
    width: rotated ? video.height : video.width,
    height: rotated ? video.width : video.height,
    durationSeconds: Number.parseFloat(data.format?.duration ?? "0") || 0,
    hasAudio: streams.some((stream) => stream.codec_type === "audio"),
  };
}

/** Executa ffmpeg/ffprobe; rejeita com o fim do stderr quando o processo falha ou excede o tempo. */
export function runTool(command: string, args: string[], timeoutMs: number): Promise<string> {
  return new Promise((resolve, reject) => {
    const child = spawn(command, args, { stdio: ["ignore", "pipe", "pipe"] });
    let stdout = "";
    let stderr = "";
    child.stdout.on("data", (chunk: Buffer) => { stdout += chunk.toString(); });
    child.stderr.on("data", (chunk: Buffer) => { stderr = (stderr + chunk.toString()).slice(-2000); });
    const timer = setTimeout(() => child.kill("SIGKILL"), timeoutMs);
    child.on("error", (error) => {
      clearTimeout(timer);
      reject(Object.assign(new Error(`${command}: ${error.message}`), { name: "TranscodeError" }));
    });
    child.on("close", (code, signal) => {
      clearTimeout(timer);
      if (code === 0) return resolve(stdout);
      const reason = signal ? `interrompido (${signal})` : `código ${code}`;
      reject(Object.assign(new Error(`${command} ${reason}: ${stderr.trim()}`), { name: "TranscodeError" }));
    });
  });
}

export function createFfmpegTranscoder(options: { ffmpeg?: string; ffprobe?: string; timeoutMs?: number } = {}): VideoTranscoder {
  const ffmpeg = options.ffmpeg ?? "ffmpeg";
  const ffprobe = options.ffprobe ?? "ffprobe";
  const timeoutMs = options.timeoutMs ?? 30 * 60 * 1000;

  return {
    async probe(input) {
      return parseProbe(await runTool(ffprobe, probeArgs(input), 60_000));
    },
    async rendition(input, output, source, preset) {
      await runTool(ffmpeg, renditionArgs(input, output, source, preset), timeoutMs);
      return outputSize(source, preset);
    },
    async thumbnail(input, output, source) {
      await runTool(ffmpeg, thumbnailArgs(input, output, source), 120_000);
    },
  };
}
