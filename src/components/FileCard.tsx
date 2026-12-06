"use client";

import { useState } from "react";
import type { FileRecord } from "@/models/file.model";
import { kindOf } from "@/lib/media";
import { FilePreviewModal } from "@/components/FilePreviewModal";
import { LoadedImage } from "@/components/LoadedImage";

function formatBytes(n: number) {
  if (n < 1024) return `${n} B`;
  if (n < 1024 * 1024) return `${(n / 1024).toFixed(1)} KB`;
  if (n < 1024 * 1024 * 1024) return `${(n / 1024 / 1024).toFixed(1)} MB`;
  return `${(n / 1024 / 1024 / 1024).toFixed(2)} GB`;
}

type Props = { file: FileRecord; onDeleted?: () => void; onUpdated?: () => void; layout?: "grid" | "list" };

export default function FileCard({ file, onDeleted, onUpdated, layout = "grid" }: Props) {
  const kind = kindOf(file.mimeType);
  const [deleting, setDeleting] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [preview, setPreview] = useState(false);
  const [editing, setEditing] = useState(false);
  const [saving, setSaving] = useState(false);
  const [name, setName] = useState(file.filename);
  const [description, setDescription] = useState(file.description ?? "");
  const [tagsText, setTagsText] = useState((file.tags ?? []).join(", "));
  const [genre, setGenre] = useState(file.genre ?? "");

  async function remove() {
    if (!window.confirm(`Excluir "${file.filename}"? Esta ação não pode ser desfeita.`)) {
      return;
    }
    setDeleting(true);
    setError(null);
    try {
      const response = await fetch(`/api/files?key=${encodeURIComponent(file.s3Key)}`, {
        method: "DELETE",
      });
      const json = await response.json().catch(() => ({}));
      if (!response.ok) throw new Error(json.error ?? "Não foi possível excluir o arquivo.");
      onDeleted?.();
    } catch (removeError) {
      setError(removeError instanceof Error ? removeError.message : "Não foi possível excluir o arquivo.");
    } finally {
      setDeleting(false);
    }
  }

  async function saveMeta() {
    setSaving(true);
    setError(null);
    try {
      const tags = tagsText.split(",").map((t) => t.trim()).filter(Boolean);
      const response = await fetch(`/api/files?key=${encodeURIComponent(file.s3Key)}`, {
        method: "PATCH",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ filename: name.trim(), description: description.trim(), tags, genre }),
      });
      const json = await response.json().catch(() => ({}));
      if (!response.ok) throw new Error(json.error ?? "Não foi possível salvar.");
      setEditing(false);
      (onUpdated ?? onDeleted)?.();
    } catch (e) {
      setError(e instanceof Error ? e.message : "Não foi possível salvar.");
    } finally {
      setSaving(false);
    }
  }

  const metaBlock = (
    <>
      {file.description && !editing && <p className="mt-1 text-xs text-stone-600">{file.description}</p>}
      {file.tags && file.tags.length > 0 && !editing && (
        <div className="mt-1 flex flex-wrap gap-1">
          {file.tags.map((tag) => (
            <span key={tag} className="rounded bg-sand px-1.5 py-0.5 text-[10px] text-stone-600">#{tag}</span>
          ))}
        </div>
      )}
      {file.genre && !editing && <p className="mt-1 text-xs text-stone-600">Gênero: {file.genre}</p>}
      {editing ? (
        <div className="mt-2 space-y-2">
          <input value={name} onChange={(e) => setName(e.target.value)} maxLength={150}
            className="w-full rounded-lg border border-sand-dark bg-parchment px-2 py-1.5 text-xs text-espresso" placeholder="Nome do arquivo" aria-label="Nome do arquivo" />
          <textarea value={description} onChange={(e) => setDescription(e.target.value)} maxLength={500} rows={2}
            className="w-full rounded-lg border border-sand-dark bg-parchment px-2 py-1.5 text-xs text-espresso" placeholder="Descrição" aria-label="Descrição" />
          <input value={tagsText} onChange={(e) => setTagsText(e.target.value)}
            className="w-full rounded-lg border border-sand-dark bg-parchment px-2 py-1.5 text-xs text-espresso" placeholder="Tags (separadas por vírgula)" aria-label="Tags" />
          <input value={genre} onChange={(e) => setGenre(e.target.value)} maxLength={100}
            className="w-full rounded-lg border border-sand-dark bg-parchment px-2 py-1.5 text-xs text-espresso" placeholder="Gênero" aria-label="Gênero" />
          <div className="flex gap-2">
            <button type="button" onClick={saveMeta} disabled={saving || !name.trim()} className="rounded-lg bg-espresso px-3 py-1.5 text-xs text-amber-50 hover:bg-espresso-light disabled:opacity-50">{saving ? "Salvando…" : "Salvar"}</button>
            <button type="button" onClick={() => { setEditing(false); setName(file.filename); setDescription(file.description ?? ""); setTagsText((file.tags ?? []).join(", ")); setGenre(file.genre ?? ""); }} className="rounded-lg border border-sand-dark px-3 py-1.5 text-xs text-espresso hover:bg-sand">Cancelar</button>
          </div>
        </div>
      ) : (
        <div className="mt-2 flex flex-wrap gap-2">
          {file.viewUrl && (
            <button type="button" onClick={() => setPreview(true)} className="rounded-lg bg-espresso px-3 py-1.5 text-xs text-amber-50 transition-colors hover:bg-espresso-light">Abrir</button>
          )}
          <button type="button" onClick={() => setEditing(true)} className="rounded-lg border border-sand-dark bg-cream px-3 py-1.5 text-xs text-espresso hover:bg-sand">Editar</button>
          <button type="button" onClick={remove} disabled={deleting} className="rounded-lg border border-red-200 bg-red-50 px-3 py-1.5 text-xs text-red-700 hover:bg-red-100 disabled:opacity-50">
            {deleting ? "Excluindo…" : "Excluir"}
          </button>
        </div>
      )}
    </>
  );

  if (layout === "list") {
    return (
      <div className="rounded-2xl border border-sand bg-cream p-3 shadow-sm">
        <div className="flex items-center gap-3">
          <div className="flex h-14 w-20 shrink-0 items-center justify-center overflow-hidden rounded-lg bg-sand">
            {kind === "image" && file.viewUrl ? (
              <LoadedImage src={file.viewUrl} alt={file.filename} className="h-full w-full" imgClassName="h-full w-full object-cover" />
            ) : kind === "video" && file.viewUrl ? (
              <video src={file.viewUrl} preload="metadata" className="h-full w-full object-cover" />
            ) : (
              <span className="p-1 text-center text-[10px] text-stone-500">{file.mimeType}</span>
            )}
          </div>
          <div className="min-w-0 flex-1">
            <p className="truncate text-sm font-medium text-espresso" title={file.filename}>{file.filename}</p>
            <p className="mt-0.5 text-xs text-stone-500">{formatBytes(file.sizeBytes)} · {file.mimeType} · {new Date(file.createdAt).toLocaleString("pt-BR")}</p>
          </div>
        </div>
        <div className="mt-2">{metaBlock}</div>
        {error && <p className="mt-1.5 text-xs text-red-600">{error}</p>}
        {preview && file.viewUrl && <FilePreviewModal file={file} onClose={() => setPreview(false)} />}
      </div>
    );
  }

  return (
    <div className="overflow-hidden rounded-2xl border border-sand bg-cream shadow-sm">
      <div className="aspect-video bg-sand flex items-center justify-center overflow-hidden">
        {kind === "image" && file.viewUrl ? (
          <LoadedImage
            src={file.viewUrl}
            alt={file.filename}
            className="h-full w-full"
            imgClassName="h-full w-full object-cover"
          />
        ) : kind === "video" && file.viewUrl ? (
          <video
            src={file.viewUrl}
            controls
            preload="metadata"
            className="h-full w-full"
          />
        ) : (
          <span className="p-4 text-center text-sm text-stone-500">
            {file.filename}
            <br />
            <span className="text-xs">Sem prévia — use o link Abrir</span>
          </span>
        )}
      </div>
      <div className="p-3">
        <p
          className="truncate text-sm font-medium text-espresso"
          title={file.filename}
        >
          {file.filename}
        </p>
        <p className="mt-0.5 text-xs text-stone-500">
          {formatBytes(file.sizeBytes)} · {file.mimeType} ·{" "}
          {new Date(file.createdAt).toLocaleString("pt-BR")}
        </p>
        {metaBlock}
        {error && <p className="mt-1.5 text-xs text-red-600">{error}</p>}
      </div>
      {preview && file.viewUrl && (
        <FilePreviewModal file={file} onClose={() => setPreview(false)} />
      )}
    </div>
  );
}
