<script lang="ts">
  // The column of icons on the left (docs/superpowers/specs/2026-10-20-bijoux-design.md, « Navigation »), as WhatsApp
  // on a computer: Discussions and Bijoux on top (the Bijoux' badge counts the invitations not answered), the
  // Réglages at the bottom (the usual dialog).
  import { badgeText } from '../lib/logic/reads'

  let { section, badge, unread = 0, onSection, onSettings }: {
    section: 'discussions' | 'bijoux'
    badge: number
    /** Unread messages, on the Discussions icon while the Bijoux are shown. */
    unread?: number
    onSection: (section: 'discussions' | 'bijoux') => void
    onSettings: () => void
  } = $props()
</script>

<nav class="rail" aria-label="Sections">
  <button type="button" class="item" class:on={section === 'discussions'} aria-current={section === 'discussions' ? 'page' : undefined}
    onclick={() => onSection('discussions')} title="Discussions" aria-label={unread > 0 ? `Discussions, ${unread} non lus` : 'Discussions'} data-testid="rail-discussions">
    <svg viewBox="0 0 24 24" width="24" height="24" aria-hidden="true"><path d="M20 11.5c0 4.1-3.6 7.5-8 7.5-1.1 0-2.2-.2-3.2-.6L4 20l1.3-3.7C4.5 15 4 13.3 4 11.5 4 7.4 7.6 4 12 4s8 3.4 8 7.5z" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linejoin="round" /></svg>
    {#if unread > 0 && section !== 'discussions'}<span class="badge neutral">{badgeText(unread)}</span>{/if}
  </button>
  <button type="button" class="item" class:on={section === 'bijoux'} aria-current={section === 'bijoux' ? 'page' : undefined}
    onclick={() => onSection('bijoux')} title="Bijoux" aria-label={badge > 0 ? `Bijoux, ${badge} à répondre` : 'Bijoux'} data-testid="rail-bijoux">
    <svg viewBox="0 0 24 24" width="24" height="24" aria-hidden="true"><rect x="3.5" y="5" width="17" height="15.5" rx="3" fill="none" stroke="currentColor" stroke-width="1.9" /><path d="M3.5 10h17M8 3v4M16 3v4" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" /></svg>
    {#if badge > 0}<span class="badge" data-testid="rail-bijoux-badge">{badgeText(badge)}</span>{/if}
  </button>
  <span class="spacer"></span>
  <button type="button" class="item" onclick={onSettings} title="Réglages" aria-label="Réglages" aria-haspopup="dialog" data-testid="rail-settings">
    <svg viewBox="0 0 24 24" width="24" height="24" aria-hidden="true"><path d="M12 15.2a3.2 3.2 0 1 0 0-6.4 3.2 3.2 0 0 0 0 6.4z" fill="none" stroke="currentColor" stroke-width="1.9" /><path d="M19.4 13.5a7.6 7.6 0 0 0 0-3l2-1.5-2-3.4-2.3.9a7.5 7.5 0 0 0-2.6-1.5L14 2.6h-4l-.5 2.4A7.5 7.5 0 0 0 6.9 6.5l-2.3-.9-2 3.4 2 1.5a7.6 7.6 0 0 0 0 3l-2 1.5 2 3.4 2.3-.9a7.5 7.5 0 0 0 2.6 1.5l.5 2.4h4l.5-2.4a7.5 7.5 0 0 0 2.6-1.5l2.3.9 2-3.4z" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linejoin="round" /></svg>
  </button>
</nav>

<style>
  .rail { width: 64px; display: flex; flex-direction: column; align-items: center; gap: 6px; padding: 12px 0; background: var(--sidebar); border-right: 1px solid var(--border); }
  .item { position: relative; width: 44px; height: 44px; border: 0; border-radius: 12px; background: none; color: var(--meta); display: grid; place-items: center; padding: 0; }
  .item:hover { background: var(--hover); color: var(--text); }
  .item.on { background: var(--selected); color: var(--accent); }
  .item:focus-visible { outline: 2px solid var(--brand); outline-offset: 1px; }
  .spacer { flex: 1; }
  .badge { position: absolute; top: 1px; right: 0; min-width: 18px; height: 18px; padding: 0 5px; border-radius: 9px; background: var(--invite-pink); color: var(--on-invite-pink);
    font-size: 11px; font-weight: 700; display: grid; place-items: center; border: 2px solid var(--sidebar); box-sizing: content-box; line-height: 1; }
  .badge.neutral { background: var(--brand); }
</style>
