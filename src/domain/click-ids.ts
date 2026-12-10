// HTML ids that GTM reads as Click ID (`click_id` in GA). Only a control whose label also appears elsewhere gets one,
// so GA can tell the copies apart. Any other button is told apart by its text, a link also by its URL.
// The analyst's GTM sheet names these values, so an id is never renamed or reused for another control.

export const CLICK_IDS = {
  /** 「카카오로 시작하기」 under the logged-out home's headline. */
  loginHomeHero: "login-home-hero",
  /** The same button in the closing card at the bottom of the logged-out home. */
  loginHomeBottom: "login-home-bottom",
  /** The login gate on /new. */
  loginNew: "login-new",
  /** 「카카오로 로그인」 on a band page seen logged out. */
  loginBand: "login-band",
  /** The login on a band invite (/join). */
  loginJoin: "login-join",
  /** 「로그인」 in the playlist top bar. */
  loginPlaylist: "login-playlist",
  /** The login in the comment sheet. */
  loginComment: "login-comment",
} as const;

export type ClickId = (typeof CLICK_IDS)[keyof typeof CLICK_IDS];
