import { BadRequestException } from "@nestjs/common";
export type Hours = { opens: string; closes: string; version: number };
export function parseHours(value: unknown): Hours {
  if (
    typeof value !== "object" ||
    !value ||
    Object.keys(value).sort().join(",") !== "closes,opens,version"
  )
    throw new BadRequestException();
  const { opens, closes, version } = value as Hours;
  const valid = (v: unknown) =>
    typeof v === "string" && /^(?:[01]\d|2[0-3]):[0-5]\d$/.test(v);
  if (
    !valid(opens) ||
    !valid(closes) ||
    opens === closes ||
    !Number.isSafeInteger(version) ||
    version < 1 ||
    version > 2147483647
  )
    throw new BadRequestException();
  return { opens, closes, version };
}
