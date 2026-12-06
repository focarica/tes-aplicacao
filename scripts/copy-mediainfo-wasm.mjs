import { copyFile, mkdir } from "node:fs/promises";

await mkdir("public", { recursive: true });
const wasm = "node_modules/mediainfo.js/dist/MediaInfoModule.wasm";
await copyFile(wasm, "public/MediaInfoModule.wasm");
await copyFile(wasm, "node_modules/mediainfo.js/dist/esm-bundle/MediaInfoModule.wasm");
