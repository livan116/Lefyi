import "reflect-metadata";
import {
  Controller,
  Body,
  Res,
  Delete,
  Get,
  Put,
  Post,
  Param,
  Module,
  Headers,
  ParseUUIDPipe,
  UnauthorizedException,
  HttpException,
  Inject,
} from "@nestjs/common";
import { APP_GUARD, NestFactory } from "@nestjs/core";
import { ThrottlerModule, ThrottlerGuard } from "@nestjs/throttler";
import helmet from "helmet";
import { randomUUID } from "node:crypto";
import type { Request, Response, NextFunction } from "express";
import { Workspaces } from "./workspaces";
import { parseHours } from "./hours";
import type { NestExpressApplication } from "@nestjs/platform-express";
import { DemoIdentity, type Identity } from "./identity";

function bearer(header?: string) {
  const token = header?.match(/^Bearer ([^ ]+)$/)?.[1];
  if (!token) throw new UnauthorizedException();
  return token;
}
@Controller("me")
class DirectoryController {
  constructor(
    @Inject("identity") private auth: Identity,
    private store: Workspaces,
  ) {}
  @Get("branches")
  async list(@Headers("authorization") header: string) {
    return this.store.directory(await this.auth.verify(bearer(header)));
  }
  @Put("branches/:id/hours")
  async updateHours(
    @Headers("authorization") header: string,
    @Param("id", new ParseUUIDPipe({ version: "4" })) id: string,
    @Body() body: unknown,
    @Res({ passthrough: true }) response: Response,
  ) {
    return this.store.updateHours(
      await this.auth.verify(bearer(header)),
      id,
      parseHours(body),
      response.get("X-Request-Id")!,
    );
  }
  @Put("branches/:id")
  async select(
    @Headers("authorization") header: string,
    @Param("id", new ParseUUIDPipe({ version: "4" })) id: string,
  ) {
    return this.store.directory(await this.auth.verify(bearer(header)), id);
  }
}
@Controller("demo")
class DemoController {
  constructor(@Inject("identity") private auth: DemoIdentity) {}
  @Post(":actor")
  login(@Param("actor") actor: string) {
    return this.auth.issue(actor);
  }
  @Delete()
  logout(@Headers("authorization") header: string) {
    this.auth.revoke(bearer(header));
    return { signedOut: true };
  }
}
export async function createApp(store: Workspaces, identity: Identity) {
  await store.checkRole();
  @Module({
    imports: [ThrottlerModule.forRoot([{ ttl: 60000, limit: 60 }])],
    controllers: [
      DirectoryController,
      ...(identity instanceof DemoIdentity ? [DemoController] : []),
    ],
    providers: [
      { provide: "identity", useValue: identity },
      { provide: Workspaces, useValue: store },
      { provide: APP_GUARD, useClass: ThrottlerGuard },
    ],
  })
  class ApiModule {}
  const app = await NestFactory.create<NestExpressApplication>(ApiModule, {
    logger: false,
    abortOnError: false,
    bodyParser: false,
  });
  app.setGlobalPrefix("api/v1");
  app.use(helmet());
  app.use((_req: Request, res: Response, next: NextFunction) => {
    res.set("Cache-Control", "no-store").set("X-Request-Id", randomUUID());
    next();
  });
  app.useBodyParser("json", { limit: "4kb" });
  app.useGlobalFilters({
    catch(error, host) {
      const res = host.switchToHttp().getResponse<Response>();
      const status = error instanceof HttpException ? error.getStatus() : 503;
      const codes: Record<number, string> = {
        400: "invalid_request",
        401: "sign_in_required",
        403: "access_denied",
        404: "not_found",
        409: "stale_version",
        429: "rate_limited",
      };
      res.status(status).json({
        code: codes[status] ?? "unavailable",
        requestId: res.get("X-Request-Id"),
      });
    },
  });
  await app.init();
  return app;
}
