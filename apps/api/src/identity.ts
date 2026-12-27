import { UnauthorizedException } from "@nestjs/common";
import { createRemoteJWKSet, jwtVerify } from "jose";
import { randomBytes } from "node:crypto";
export interface Identity {
  verify(token: string): Promise<string>;
}

export class ManagedIdentity implements Identity {
  private keys;
  constructor(
    private issuer: string,
    private audience: string,
    jwks: string,
  ) {
    if (
      !audience ||
      ![issuer, jwks].every((url) => new URL(url).protocol === "https:")
    )
      throw Error("Invalid identity configuration");
    this.keys = createRemoteJWKSet(new URL(jwks));
  }
  async verify(token: string) {
    try {
      const { payload } = await jwtVerify(token, this.keys, {
        issuer: this.issuer,
        audience: this.audience,
        algorithms: ["RS256"],
        requiredClaims: ["exp", "sub", "iat"],
        maxTokenAge: "15m",
      });
      if (!payload.sub) throw new UnauthorizedException();
      return JSON.stringify([this.issuer, payload.sub]);
    } catch {
      throw new UnauthorizedException();
    }
  }
}

export class DemoIdentity implements Identity {
  private sessions = new Map<string, { principal: string; expires: number }>();
  constructor() {
    if (!["development", "test"].includes(process.env.NODE_ENV ?? ""))
      throw Error("Local demo only");
  }
  issue(actor: string) {
    if (!["owner", "staff", "student", "recruit", "founder"].includes(actor))
      throw new UnauthorizedException();
    for (const [key, s] of this.sessions)
      if (s.expires <= Date.now()) this.sessions.delete(key);
    const token = randomBytes(32).toString("hex");
    this.sessions.set(token, {
      principal: "demo:" + actor,
      expires: Date.now() + 900000,
    });
    return { token };
  }
  async verify(token: string) {
    const session = this.sessions.get(token);
    if (!session || session.expires <= Date.now())
      throw new UnauthorizedException();
    return session.principal;
  }
  revoke(token: string) {
    this.sessions.delete(token);
  }
}
