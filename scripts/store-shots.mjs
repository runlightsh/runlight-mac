// Draws the Mac App Store screenshots in runlight.sh's own style: the page's headline on the left, and on
// the right the same paper-cut stage the runlight.sh/mac page shows, copied from the page itself (the menu
// bar, the popover, the notification). The sites in them are the page's made-up ones.
//
//   cd ../runlight-website && npm run dev      in another terminal, so the site is served on localhost:4330
//   node scripts/store-shots.mjs [out folder]   (default build/store-shots)
//
// Each screenshot is 2880 by 1800, the largest size App Store Connect takes for a Mac app. It needs
// playwright-core from the website's node_modules, and Google Chrome or Playwright's Chromium (CHROMIUM).
import { existsSync, mkdirSync } from "node:fs";
import { createRequire } from "node:module";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
const WEBSITE = resolve(HERE, "../../runlight-website");
const OUT = resolve(process.argv[2] ?? join(HERE, "../build/store-shots"));
const BASE = process.env.SITE_URL ?? "http://localhost:4330";
const CHROME = process.env.CHROMIUM ?? "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";

const require = createRequire(join(WEBSITE, "package.json"));
const where = dirname(require.resolve("playwright-core/package.json"));
const { chromium } = createRequire(join(where, "package.json"))(where);
if (!existsSync(CHROME)) throw new Error(`No browser at ${CHROME}; set CHROMIUM to one`);

/**
 * Each screenshot: the stage to copy from the page (by its figure's class), the section whose headline goes
 * beside it, a sentence under the headline, and the theme the page is shown in.
 */
const SHOTS = [
  { name: "1-menu-bar", figure: "stage-mac", section: ".mac-hero", theme: "dark",
    lede: "Runlight for Mac shows today’s visitors for each of your sites next to the same time yesterday." },
  { name: "2-site-detail", figure: "stage-detail", section: "#detail", theme: "dark",
    lede: "A site opens in place with a larger chart, its numbers for the day, and the pages people are reading now." },
  { name: "3-spike-alerts", figure: "stage-alerts", section: "#alerts", theme: "dark",
    lede: "When a site jumps well past what is usual for the hour, the notification names the source that sent the traffic." },
  { name: "4-light", figure: "stage-mac", section: "#sites", theme: "light",
    lede: "Every line has the visitors so far today, the change against yesterday, and a small chart of the day." },
];

const CSS = `
  html, body { margin: 0; overflow: hidden; }
  .store { position: relative; width: 1440px; height: 900px; overflow: hidden; font-family: var(--sans); }
  .store.dark { color: #fff; background: #121214; }
  .store.light { color: #121214; background: #fafafa; }
  .store-brand { position: absolute; left: 88px; top: 80px; margin: 0; display: flex; align-items: center; gap: 14px; font: 700 30px/1 var(--sans); letter-spacing: -0.02em; }
  .store-brand .mark { width: 44px; height: 44px; }
  .store-say { position: absolute; left: 88px; top: 150px; bottom: 130px; width: 560px; display: flex; align-items: center; }
  .store h1 { margin: 0; font: 700 74px/1.04 var(--sans); letter-spacing: -0.035em; text-wrap: balance; }
  .store-lede { margin: 28px 0 0; font: 400 25px/1.42 var(--sans); max-width: 540px; text-wrap: pretty; }
  .store-url { position: absolute; left: 88px; bottom: 76px; margin: 0; font: 400 22px/1 var(--mono); }
  .store-url b { color: #16a34a; font-weight: 400; }
  .store.dark .store-url b { color: #4ade80; }
  .store-stage { position: absolute; left: 712px; top: 56px; bottom: 56px; right: 56px; border-radius: 32px; overflow: hidden; box-shadow: 0 0 0 1px rgba(127, 127, 127, .16); }
  .store-stage > figure.stage { position: absolute; inset: 0; width: 100%; height: 100%; max-width: none; margin: 0; aspect-ratio: auto; border-radius: 0; }
  /* Everything as it ends up once the page has played it in: no fades, slides, or lines still drawing. */
  .store *, .store *::before, .store *::after { animation: none !important; transition: none !important; }
  .store .spike-now { stroke-dasharray: none; stroke-dashoffset: 0; }
`;

mkdirSync(OUT, { recursive: true });
const browser = await chromium.launch({ executablePath: CHROME });
try {
  for (const shot of SHOTS) {
    const page = await browser.newPage({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: 2 });
    await page.addInitScript((theme) => localStorage.setItem("runlight_site_theme", theme), shot.theme);
    await page.goto(`${BASE}/mac/`, { waitUntil: "networkidle" });
    await page.evaluate(() => document.fonts.ready);
    await page.evaluate(({ shot, css }) => {
      const section = document.querySelector(shot.section);
      const headline = section.querySelector("h1, h2").textContent.replace(/\s+/g, " ").trim();
      const figure = document.querySelector(`figure.${shot.figure}`).cloneNode(true);
      // As the page shows a stage once it's scrolled to.
      figure.classList.add("in-view");
      // Every image now, not when scrolled to.
      figure.querySelectorAll("img").forEach((img) => img.removeAttribute("loading"));
      const mark = document.querySelector(".top .brand .mark").outerHTML;
      document.body.innerHTML = `
<div class="store ${shot.theme}">
  <p class="store-brand">${mark}<span>Runlight</span></p>
  <div class="store-say"><div><h1></h1><p class="store-lede"></p></div></div>
  <p class="store-url">runlight.sh<b>/mac</b></p>
  <div class="store-stage"></div>
</div>`;
      document.querySelector(".store h1").textContent = headline;
      document.querySelector(".store-lede").textContent = shot.lede;
      document.querySelector(".store-stage").append(figure);
      const style = document.createElement("style");
      style.textContent = css;
      document.head.append(style);
    }, { shot, css: CSS });
    await page.waitForFunction(() => [...document.images].every((i) => i.complete && i.naturalWidth > 0));
    await page.screenshot({ path: join(OUT, `${shot.name}.png`) });
    await page.close();
    console.log(`${shot.name}.png`);
  }
} finally {
  await browser.close();
}
console.log(`Wrote ${SHOTS.length} screenshots to ${OUT}`);
