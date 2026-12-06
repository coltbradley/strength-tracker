import { z } from "zod";
import { ToolError } from "./errors.ts";

/** Trim a text field and keep its limit in Unicode code points (Postgres
 * char_length), rather than JavaScript UTF-16 code units. */
export function trimmedText(maxCharacters: number, field: string) {
  return z.string().transform((value) => value.trim()).refine(
    (value) => Array.from(value).length >= 1,
    { message: `${field} must not be blank.` },
  ).refine(
    (value) => Array.from(value).length <= maxCharacters,
    { message: `${field} must be ${maxCharacters} characters or fewer.` },
  );
}

// Keep in step with exercises_name_plain in
// 20260905020000_exercise_name_bounds.sql. NUL cannot be stored in Postgres
// text, so reject it here too. Unicode letters, marks, symbols and spaces are
// otherwise accepted, including non-Latin scripts.
const INVISIBLE_OR_CONTROL =
  /[\u0000-\u001f\u007f-\u009f\u00ad\u200b-\u200f\u2028\u2029\u202a-\u202e\u2060-\u2064\u2066-\u206f\ufeff\ufff9-\ufffb]/u;

export function trimmedSingleLineName(maxCharacters: number, field: string) {
  return trimmedText(maxCharacters, field).refine(
    (value) => !INVISIBLE_OR_CONTROL.test(value),
    { message: `${field} must be printable single-line text.` },
  );
}

/** numeric(p,s) admits at most p-s integer digits and s fractional digits. */
export function finiteNumericColumn(
  precision: number,
  scale: number,
  field: string,
  minimum: number,
) {
  const maximum = 10 ** (precision - scale) - 10 ** -scale;
  const maxFractionalDigits = scale;
  return z.number().finite().min(minimum).max(maximum).refine(
    (value) => {
      const [mantissa, exponentText] = String(value).toLowerCase().split("e");
      const exponent = exponentText === undefined ? 0 : Number(exponentText);
      const fractionalDigits = (mantissa!.split(".")[1]?.length ?? 0) -
        exponent;
      return fractionalDigits <= maxFractionalDigits;
    },
    { message: `${field} supports at most ${scale} decimal places.` },
  );
}

/** No tighter stored-evidence quota exists. Reuse the MCP's enforced request
 * byte ceiling rather than inventing a separate product limit. */
export function assertEvidenceWithinRequestLimit(
  evidence: Record<string, unknown>,
  maxRequestBytes: number,
): void {
  const bytes = new TextEncoder().encode(JSON.stringify(evidence)).byteLength;
  if (bytes > maxRequestBytes) {
    throw new ToolError(
      `evidence is ${bytes} bytes; it must fit within the MCP request limit of ${maxRequestBytes} bytes.`,
    );
  }
}
