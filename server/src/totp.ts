import { createHmac, randomInt, timingSafeEqual } from 'node:crypto';

/** Codes nach RFC 6238 mit den Vorgaben, die alle Authenticator-Apps können: SHA-1, 6 Stellen, 30 s. */
const PERIOD_S = 30;
/** So viele Zeitschritte darf die Uhr des Handys daneben liegen. */
const WINDOW = 1;

export function totpCode(secret: Buffer, step: number): string {
  const counter = Buffer.alloc(8);
  counter.writeBigUInt64BE(BigInt(step));
  const mac = createHmac('sha1', secret).update(counter).digest();
  const offset = mac[19]! & 15;
  return String((mac.readUInt32BE(offset) & 0x7fffffff) % 1_000_000).padStart(6, '0');
}

export function currentStep(now = Date.now()): number {
  return Math.floor(now / 1000 / PERIOD_S);
}

/** Zeitschritt, zu dem [code] passt; nur nach [after], denn jeder Code gilt einmal. */
export function totpStep(secret: Buffer, code: string, after: number, now = Date.now()): number | null {
  const digits = code.replace(/\s/g, '');
  if (!/^\d{6}$/.test(digits)) return null;
  const current = currentStep(now);
  for (let step = current - WINDOW; step <= current + WINDOW; step++) {
    if (step > after && timingSafeEqual(Buffer.from(totpCode(secret, step)), Buffer.from(digits))) return step;
  }
  return null;
}

const ALPHABET = '23456789abcdefghjkmnpqrstuvwxyz';

/** Einmal-Codes für den Fall, dass das Handy weg ist (je rund 50 Bit). */
export function newRecoveryCodes(): string[] {
  const part = () => Array.from({ length: 5 }, () => ALPHABET[randomInt(ALPHABET.length)]).join('');
  return Array.from({ length: 8 }, () => `${part()}-${part()}`);
}

export function normalizeRecoveryCode(code: string): string {
  return code.toLowerCase().replace(/[\s-]/g, '');
}
