const fs = require("fs");
const path = require("path");
const { spawnSync } = require("child_process");

const command = process.argv[2];
const invokedCwd = process.cwd();
const projectRoot = fs.realpathSync.native(path.resolve(__dirname, ".."));

if (invokedCwd !== projectRoot) {
  const result = spawnSync(
    process.platform === "win32" ? "npm.cmd" : "npm",
    ["run", `${command}:next`, "--", command, ...process.argv.slice(3)],
    { cwd: projectRoot, env: process.env, stdio: "inherit", shell: process.platform === "win32" },
  );

  if (result.error) {
    console.error(result.error);
    process.exit(1);
  }

  process.exit(result.status ?? (result.signal ? 1 : 0));
}

process.chdir(projectRoot);
const env = {
  ...process.env,
  INIT_CWD: projectRoot,
  PWD: projectRoot,
  npm_config_prefix: projectRoot,
  npm_config_local_prefix: projectRoot,
  npm_package_json: path.join(projectRoot, "package.json"),
};

const nextBin = require.resolve("next/dist/bin/next");
const result = spawnSync(process.execPath, [nextBin, ...process.argv.slice(2)], {
  cwd: projectRoot,
  env,
  stdio: "inherit",
});

if (result.error) {
  console.error(result.error);
  process.exit(1);
}

process.exit(result.status ?? (result.signal ? 1 : 0));
