import {
  BadRequestException,
  ServiceUnavailableException,
} from "@nestjs/common";
import sharp from "sharp";
import { execFile } from "node:child_process";
import { promisify } from "node:util";
import { mkdtemp, writeFile, readFile, unlink, rmdir } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";

export async function scanPhoto(bytes: Buffer) {
  const dir = await mkdtemp(join(tmpdir(), "lefyi-quarantine-"));
  const file = join(dir, "upload.bin");
  try {
    await writeFile(file, bytes, { mode: 0o600, flag: "wx" });
    const windows = process.platform === "win32";
    await promisify(execFile)(
      windows ? "C:/Program Files/Windows Defender/MpCmdRun.exe" : "clamscan",
      windows
        ? ["-Scan", "-ScanType", "3", "-File", file]
        : ["--no-summary", file],
      { windowsHide: true, timeout: 15000, maxBuffer: 8192 },
    );
    if (!(await readFile(file)).equals(bytes))
      throw new Error("Quarantine changed");
  } finally {
    await unlink(file).catch(() => undefined);
    await rmdir(dir);
  }
}

export async function cleanPhoto(
  bytes: Buffer,
  mime: string,
  scan = scanPhoto,
) {
  if (
    !Buffer.isBuffer(bytes) ||
    bytes.length > 2097152 ||
    bytes.length < 10 ||
    !(
      (mime === "image/jpeg" &&
        bytes.subarray(0, 3).toString("hex") === "ffd8ff") ||
      (mime === "image/png" &&
        bytes.subarray(0, 8).toString("hex") === "89504e470d0a1a0a")
    )
  )
    throw new BadRequestException();
  try {
    await scan(bytes);
  } catch {
    throw new ServiceUnavailableException();
  }
  try {
    const source = sharp(bytes, {
      limitInputPixels: 16000000,
      failOn: "warning",
    });
    const info = await source.metadata();
    if (
      info.format !== (mime === "image/jpeg" ? "jpeg" : "png") ||
      (info.pages ?? 1) !== 1
    )
      throw new BadRequestException();
    return await source
      .rotate()
      .resize({
        width: 1280,
        height: 1280,
        fit: "inside",
        withoutEnlargement: true,
      })
      .jpeg({ quality: 80 })
      .toBuffer();
  } catch {
    throw new BadRequestException();
  }
}
