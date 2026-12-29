import {
  generateAuthenticationOptions,
  generateRegistrationOptions,
  verifyAuthenticationResponse,
  verifyRegistrationResponse,
} from '@simplewebauthn/server';
import type { AuthenticationResponseJSON, RegistrationResponseJSON } from '@simplewebauthn/server';

import { ErrorCode, ProtocolError } from './protocol.ts';

/**
 * Passkeys (WebAuthn).
 *
 * Neben dem Nachweis für die Anmeldung liefert ein Passkey über die
 * Erweiterung PRF einen geheimen Wert, den der Server nie sieht. Mit ihm
 * verschlüsselt die App den Sync-Code der Familie (`box`), sodass die
 * Anmeldung ohne Passwort auskommt.
 */
export interface Passkey {
  /** Credential-ID (base64url). */
  id: string;
  account: string;
  rpId: string;
  name: string;
  publicKey: Buffer;
  counter: number;
  box: string;
  createdAt: number;
}

/** Gegenstelle für WebAuthn: Domain und erlaubte Herkunft der Clients. */
export interface RelyingParty {
  id: string;
  /** Herkunft der Android-App (`android:apk-key-hash:…`). */
  androidOrigins: string[];
}

/**
 * Aus dem Host, unter dem der Client den Server anspricht. Ihm zu glauben ist
 * unkritisch: Authenticator und Browser binden jeden Passkey selbst an die
 * Domain, und beides wird hier verglichen.
 */
export function relyingParty(host: string | undefined, fingerprints: string[]): RelyingParty {
  return {
    id: (host ?? '').toLowerCase().replace(/:\d+$/, ''),
    androidOrigins: fingerprints.map(
      (f) => `android:apk-key-hash:${Buffer.from(f.replaceAll(':', ''), 'hex').toString('base64url')}`,
    ),
  };
}

/** Inhalt von `/.well-known/assetlinks.json`. */
export function assetLinks(fingerprints: string[]): unknown {
  return [
    {
      relation: ['delegate_permission/common.get_login_creds'],
      target: {
        namespace: 'android_app',
        package_name: 'com.lotterfriends.tarnolink',
        sha256_cert_fingerprints: fingerprints,
      },
    },
  ];
}

const CHALLENGE_TTL_MS = 5 * 60 * 1000;
const MAX_CHALLENGES = 10_000;

const invalid = (message = 'Der Passkey wurde nicht angenommen') =>
  new ProtocolError(ErrorCode.passkeyInvalid, message);

export class PasskeyVerifier {
  /** Offene Challenges: Zweck und Ablauf. Jede gilt einmal. */
  private readonly challenges = new Map<string, { purpose: string; expiresAt: number }>();

  sweep(now = Date.now()): void {
    for (const [k, c] of this.challenges) if (c.expiresAt <= now) this.challenges.delete(k);
  }

  private remember(challenge: string, purpose: string): void {
    // Die älteste weicht, damit viele Anfragen den Speicher nicht füllen.
    if (this.challenges.size >= MAX_CHALLENGES) this.challenges.delete(this.challenges.keys().next().value!);
    this.challenges.set(challenge, { purpose, expiresAt: Date.now() + CHALLENGE_TTL_MS });
  }

  private check(purpose: string): (challenge: string) => boolean {
    return (challenge) => {
      const c = this.challenges.get(challenge);
      this.challenges.delete(challenge);
      return c !== undefined && c.purpose === purpose && c.expiresAt > Date.now();
    };
  }

  async registrationOptions(rp: RelyingParty, account: { id: string; user: string }, existing: Passkey[]) {
    const options = await generateRegistrationOptions({
      rpName: 'Tarno Link',
      rpID: rp.id,
      userID: Buffer.from(account.id, 'hex'),
      userName: account.user,
      attestationType: 'none',
      excludeCredentials: existing.filter((k) => k.rpId === rp.id).map((k) => ({ id: k.id })),
      authenticatorSelection: { residentKey: 'required', userVerification: 'required' },
    });
    this.remember(options.challenge, `add|${account.id}`);
    return { ...options };
  }

  async verifyRegistration(rp: RelyingParty, accountId: string, response: unknown) {
    try {
      const { verified, registrationInfo } = await verifyRegistrationResponse({
        response: response as RegistrationResponseJSON,
        expectedChallenge: this.check(`add|${accountId}`),
        expectedOrigin: originOf(rp, response),
        expectedRPID: rp.id,
        requireUserVerification: true,
      });
      if (!verified) throw invalid();
      const { id, publicKey, counter } = registrationInfo.credential;
      return { id, publicKey: Buffer.from(publicKey), counter };
    } catch (e) {
      throw rejected(e);
    }
  }

  async loginOptions(rp: RelyingParty) {
    const options = await generateAuthenticationOptions({ rpID: rp.id, userVerification: 'required' });
    this.remember(options.challenge, 'login');
    return { ...options };
  }

  async verifyLogin(
    rp: RelyingParty,
    response: unknown,
    store: { passkey(id: string): Promise<Passkey | null>; setPasskeyCounter(id: string, n: number): Promise<void> },
  ): Promise<Passkey> {
    const id = (response as { id?: unknown } | null)?.id;
    const passkey = typeof id === 'string' ? await store.passkey(id) : null;
    if (!passkey || passkey.rpId !== rp.id) throw invalid('Dieser Passkey gehört zu keinem Konto mehr');
    try {
      const { verified, authenticationInfo } = await verifyAuthenticationResponse({
        response: response as AuthenticationResponseJSON,
        expectedChallenge: this.check('login'),
        expectedOrigin: originOf(rp, response),
        expectedRPID: rp.id,
        credential: { id: passkey.id, publicKey: new Uint8Array(passkey.publicKey), counter: passkey.counter },
        requireUserVerification: true,
      });
      if (!verified) throw invalid();
      await store.setPasskeyCounter(passkey.id, authenticationInfo.newCounter);
      return passkey;
    } catch (e) {
      throw rejected(e);
    }
  }
}

function rejected(e: unknown): ProtocolError {
  if (e instanceof ProtocolError) return e;
  console.warn(`Passkey abgelehnt: ${(e as Error).message}`);
  return invalid();
}

/** Herkunft laut Client, wenn sie zu [rp] passt: HTTPS auf der Domain, localhost oder die Android-App. */
function originOf(rp: RelyingParty, response: unknown): string {
  const data = (response as { response?: { clientDataJSON?: unknown } } | null)?.response?.clientDataJSON;
  if (typeof data !== 'string') throw invalid();
  const { origin } = JSON.parse(Buffer.from(data, 'base64url').toString('utf8')) as { origin?: unknown };
  if (typeof origin !== 'string') throw invalid();
  if (rp.androidOrigins.includes(origin)) return origin;
  const url = new URL(origin);
  const secure = url.protocol === 'https:' || url.hostname === 'localhost';
  if (!secure || url.hostname !== rp.id) throw invalid();
  return origin;
}
