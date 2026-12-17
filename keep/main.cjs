// Does Windows give back text that was stored with safeStorage, after different ways of closing?
const { app, BrowserWindow, safeStorage } = require("electron"), fs = require("fs"), path = require("path");
const [mode, how, wait] = process.env.T.split(",");
app.setPath("userData", process.env.D);
app.on("window-all-closed", () => app.quit());
app.whenReady().then(async () => {
  fs.mkdirSync(process.env.D, { recursive: true });
  const w = new BrowserWindow({ width: 300, height: 200 }), f = path.join(process.env.D, "code.bin"), out = (s) => fs.appendFileSync(process.env.D + ".txt", s + "\n");
  if (mode === "save") {
    fs.writeFileSync(f, await safeStorage.encryptStringAsync("HELLO"));
    setTimeout(() => { const ls = path.join(process.env.D, "Local State"); out(`  key file when closing: ${fs.existsSync(ls) && fs.readFileSync(ls, "utf8").includes("os_crypt")}`);
      if (how === "close") w.close(); else if (how === "exit") app.exit(0); else process.kill(process.pid, "SIGKILL"); }, Number(wait) * 1000);
  } else {
    try { const r = await safeStorage.decryptStringAsync(fs.readFileSync(f)); out(`  read back: ${r.result === "HELLO"} reencrypt=${r.shouldReEncrypt}`); } catch (e) { out(`  read back: FAILED ${e.message}`); }
    app.exit(0);
  }
});
