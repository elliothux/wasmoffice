interface SealedCredential {
  readonly iv: Uint8Array<ArrayBuffer>;
  readonly ciphertext: ArrayBuffer;
}

interface SealedCommand<T> {
  readonly value: T;
  readonly key?: CryptoKey;
  readonly credentials?: readonly SealedCredential[];
}

async function credentials(
  value: unknown,
  transform: (value: unknown) => Promise<unknown>,
): Promise<void> {
  if (!value || typeof value !== "object") return;
  if (Array.isArray(value)) {
    for (const member of value) await credentials(member, transform);
    return;
  }
  const prototype: unknown = Object.getPrototypeOf(value);
  if (prototype !== Object.prototype && prototype !== null) return;
  for (const name of Object.keys(value)) {
    const member: unknown = Reflect.get(value, name);
    if (name === "password" && member !== undefined)
      Reflect.set(value, name, await transform(member));
    else await credentials(member, transform);
  }
}

/** Keep credentials opaque in the browser journal using a non-extractable key. */
export async function sealCredentials<T>(value: T): Promise<SealedCommand<T>> {
  const owned = structuredClone(value);
  const encoder = new TextEncoder();
  const sealed: SealedCredential[] = [];
  let key: CryptoKey | undefined;
  await credentials(owned, async (password) => {
    if (typeof password !== "string" || !password.length) return password;
    key ??= await crypto.subtle.generateKey(
      { name: "AES-GCM", length: 256 },
      false,
      ["encrypt", "decrypt"],
    );
    const iv = crypto.getRandomValues(new Uint8Array(12));
    const ciphertext = await crypto.subtle.encrypt(
      { name: "AES-GCM", iv },
      key,
      encoder.encode(password),
    );
    return { credential: sealed.push({ iv, ciphertext }) - 1 };
  });
  return key ? { value: owned, key, credentials: sealed } : { value };
}

export async function openCredentials(value: unknown): Promise<unknown> {
  if (!value || typeof value !== "object" || !("value" in value))
    throw new Error("Invalid recovery storage record");
  if (!("key" in value)) return value.value;
  if (
    !(value.key instanceof CryptoKey) ||
    !("credentials" in value) ||
    !Array.isArray(value.credentials) ||
    value.credentials.length > 32
  )
    throw new Error("Invalid recovery credentials");
  const key = value.key;
  const sealed: unknown[] = value.credentials;
  const decoder = new TextDecoder("utf-8", { fatal: true });
  let next = 0;
  await credentials(value.value, async (field) => {
    if (typeof field === "string" && field.length === 0) return field;
    if (
      !field ||
      typeof field !== "object" ||
      !("credential" in field) ||
      field.credential !== next
    )
      throw new Error("Recovery credential order does not match");
    const entry = sealed[next++];
    if (
      !entry ||
      typeof entry !== "object" ||
      !("iv" in entry) ||
      !(entry.iv instanceof Uint8Array) ||
      entry.iv.byteLength !== 12 ||
      !("ciphertext" in entry) ||
      !(entry.ciphertext instanceof ArrayBuffer)
    )
      throw new Error("Recovery credential is damaged");
    return decoder.decode(
      await crypto.subtle.decrypt(
        { name: "AES-GCM", iv: new Uint8Array(entry.iv) },
        key,
        entry.ciphertext,
      ),
    );
  });
  if (next !== sealed.length) throw new Error("Unused recovery credentials");
  return value.value;
}
