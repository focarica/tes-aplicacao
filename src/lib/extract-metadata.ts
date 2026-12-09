"use client";

import type { ContentMetadata } from "@/models/file.model";

type Track = Record<string, unknown>;

function number(value: unknown) {
  if (typeof value === "number" && Number.isFinite(value)) return value;
  if (typeof value === "string") {
    const parsed = Number.parseFloat(value.replace(",", "."));
    if (Number.isFinite(parsed)) return parsed;
  }
  return undefined;
}

function text(value: unknown) {
  return typeof value === "string" && value.length ? value : undefined;
}

export async function extractMetadata(file: File): Promise<ContentMetadata> {
  const [{ default: mediaInfoFactory }, exifr] = await Promise.all([
    import("mediainfo.js"),
    import("exifr"),
  ]);
  const mediaInfo = await mediaInfoFactory({
    locateFile: () => "/MediaInfoModule.wasm",
    chunkSize: 1024 * 1024,
  });

  try {
    const result = await mediaInfo.analyzeData(file.size, async (size, offset) =>
      new Uint8Array(await file.slice(offset, offset + size).arrayBuffer()),
    );
    const tracks = ((result as unknown as { media?: { track?: Track[] } }).media?.track ?? []);
    const general = tracks.find((track) => track["@type"] === "General") ?? {};
    const video = tracks.find((track) => track["@type"] === "Video") ?? {};
    const audio = tracks.find((track) => track["@type"] === "Audio") ?? {};
    const image = tracks.find((track) => track["@type"] === "Image") ?? video;
    const metadata: ContentMetadata = {};

    if (file.type.startsWith("image/")) {
      const exif = await exifr.parse(file).catch(() => undefined);
      const cleanExif = exif
        ? Object.fromEntries(
            Object.entries(exif).filter(
              ([key, value]) =>
                value !== undefined &&
                !key.toLowerCase().includes("thumbnail") &&
                !ArrayBuffer.isView(value) &&
                !(value instanceof ArrayBuffer),
            ),
          )
        : undefined;
      metadata.image = {
        width: number(image.Width),
        height: number(image.Height),
        bitDepth: number(image.BitDepth),
        resolution:
          text(image.Resolution) ??
          ([number(exif?.XResolution), number(exif?.YResolution)].filter(Boolean).join(" x ") || undefined),
        ...(cleanExif && Object.keys(cleanExif).length ? { exif: cleanExif } : {}),
      };
    } else if (file.type.startsWith("video/")) {
      metadata.video = {
        durationSeconds: number(general.Duration),
        width: number(video.Width),
        height: number(video.Height),
        frameRate: number(video.FrameRate),
        videoCodec: text(video.Format),
        audioCodec: text(audio.Format),
        bitrate: number(general.OverallBitRate),
      };
    } else if (file.type.startsWith("audio/")) {
      metadata.audio = {
        durationSeconds: number(general.Duration ?? audio.Duration),
        bitrate: number(audio.BitRate ?? general.OverallBitRate),
        sampleRate: number(audio.SamplingRate),
        channels: number(audio.Channels),
        codec: text(audio.Format),
      };
    }

    return metadata;
  } finally {
    mediaInfo.close();
  }
}
