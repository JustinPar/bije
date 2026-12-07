/**
 * The site is for computers (spec 2026-10-06-web-client-design.md, section 2): on a phone it shows
 * a page that sends to the app instead. A phone is a touch screen whose short side is under
 * 600 px; a tablet, or a computer whatever its window size, keeps the site.
 */
export interface Screen {
  coarsePointer: boolean
  screenWidth: number
  screenHeight: number
}

export function isPhone(s: Screen): boolean {
  return s.coarsePointer && Math.min(s.screenWidth, s.screenHeight) < 600
}

/** The current device, read once at load. */
export function thisScreen(): Screen {
  return {
    coarsePointer: window.matchMedia('(pointer: coarse)').matches,
    screenWidth: window.screen.width,
    screenHeight: window.screen.height,
  }
}
