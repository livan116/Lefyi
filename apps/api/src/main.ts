import { local } from "./local";
async function main() {
  const server = await local();
  await server.app.listen(3100, "127.0.0.1");
  console.log("Lefyi local demo http://127.0.0.1:3100/api/v1/");
  process.once("SIGINT", () => server.close());
  process.once("SIGTERM", () => server.close());
}
main().catch(() => {
  console.error("Local demo startup failed. Check environment and ports.");
  process.exitCode = 1;
});
