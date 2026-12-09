import { describe, expect, it } from "vitest";
import { parseQueueMessage } from "../src/worker/messages";

const CONTENT = "0f8fad5b-d9cb-469f-a165-70867728950e";

function s3Event(key: string, eventName = "ObjectCreated:Put") {
  return JSON.stringify({
    Records: [{ eventName, s3: { bucket: { name: "tes-app-es2" }, object: { key, size: 10 } } }],
  });
}

describe("queue messages", () => {
  it("turns an S3 upload notification into a video job", () => {
    expect(parseQueueMessage(s3Event(`uploads/user-1/${CONTENT}__ferias.mp4`))).toEqual([
      { bucket: "tes-app-es2", key: `uploads/user-1/${CONTENT}__ferias.mp4`, userId: "user-1", contentId: CONTENT },
    ]);
  });

  it("decodes keys encoded by S3", () => {
    const [job] = parseQueueMessage(s3Event(`uploads/user-1/${CONTENT}__meu+video%28final%29.mp4`));
    expect(job.key).toBe(`uploads/user-1/${CONTENT}__meu video(final).mp4`);
  });

  it("ignores the test event sent when the notification is configured", () => {
    expect(parseQueueMessage(JSON.stringify({ Service: "Amazon S3", Event: "s3:TestEvent" }))).toEqual([]);
  });

  it.each([
    ["a removal event", s3Event(`uploads/user-1/${CONTENT}__a.mp4`, "ObjectRemoved:Delete")],
    ["an avatar", s3Event(`avatars/user-1/${CONTENT}__a.png`)],
    ["a processed output", s3Event(`processed/user-1/${CONTENT}/720p.mp4`)],
    ["a malformed key encoding", s3Event(`uploads/user-1/${CONTENT}__%E0%A4%A.mp4`)],
  ])("ignores %s", (_label, body) => {
    expect(parseQueueMessage(body)).toEqual([]);
  });

  it("rejects a body that is not JSON so the message goes to the DLQ", () => {
    expect(() => parseQueueMessage("not json")).toThrow(expect.objectContaining({ name: "InvalidQueueMessage" }));
  });
});
