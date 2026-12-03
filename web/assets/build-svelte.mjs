// Spike: builds the Inertia + Svelte bundle (svelte/app.ts) into
// priv/static/assets/js/inertia.{js,css}. The esbuild Hex binary cannot load
// plugins, and Svelte components need one, so this runs esbuild from npm.
//
//   node build-svelte.mjs            one build, with source maps
//   node build-svelte.mjs --watch    rebuild on change (config/dev.exs)
//   node build-svelte.mjs --deploy   minified, no source maps
import * as esbuild from "esbuild"
import sveltePlugin from "esbuild-svelte"

const watch = process.argv.includes("--watch")
const deploy = process.argv.includes("--deploy")

const context = await esbuild.context({
  entryPoints: { inertia: "svelte/app.ts" },
  bundle: true,
  target: "es2024",
  outdir: "../priv/static/assets/js",
  conditions: ["svelte", "browser"],
  // Hex packages (phoenix) resolve from deps/, as in config/config.exs.
  nodePaths: ["../deps"],
  mainFields: ["svelte", "browser", "module", "main"],
  minify: deploy,
  sourcemap: deploy ? false : "inline",
  logLevel: "info",
  plugins: [sveltePlugin({ compilerOptions: { css: "external", dev: !deploy } })],
})

if (watch) {
  await context.watch()
  // Phoenix stops watchers by closing stdin.
  process.stdin.on("close", () => context.dispose().then(() => process.exit(0)))
  process.stdin.resume()
} else {
  await context.rebuild()
  await context.dispose()
}
