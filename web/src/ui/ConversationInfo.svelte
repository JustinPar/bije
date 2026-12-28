<script lang="ts">
  // Infos of a conversation (spec 2026-10-20-conversation-settings-redesign-design.md, same order as the apps):
  // the header edited in place (photo menu, name and description pencils), the Silence · Classement · Ajouter
  // buttons, « Médias, liens et fichiers », the AI zone (instructions, memory, external agents), the group zone (public, role of new members,
  // quick reactions, my « Styles des autres » here), the members and their roles, leaving.
  // A Bijou's discussion (docs/superpowers/specs/2026-10-20-bijoux-design.md) takes its name, description, photo,
  // visibility and new members' role from the Bijou: none of them is edited here (the AI instructions and memory are);
  // « Inviter » invites to the Bijou, « Voir le Bijou » opens it, leaving answers « Non » (never for its owner), and
  // the AI stays. My « Styles des autres » stays: it is mine, not the group's.
  // « Bijoux » (docs/superpowers/specs/2026-11-20-conversation-bijoux-design.md), after « Médias, liens et fichiers »:
  // the Bijoux born here, up to 3 rows of the tab, then « Voir les N Bijoux » opens them all on a sub-page.
  import { untrack } from 'svelte'
  import type { Session } from '../lib/session.svelte'
  import type { Bijou, Leaderboard as Board, User, Uuid } from '../lib/api/types'
  import { addableUsers, groupActionError, groupTitleError, MAX_GROUP_TITLE } from '../lib/logic/newConversation'
  import { MUTE_CHOICES, muteSegment, muteState, muteUntil, type MuteChoice } from '../lib/logic/mute'
  import { ApiError } from '../lib/api/client'
  import { cloudAi, cloudAiHint, cloudAiQuestion, cloudAiTitle } from '../lib/logic/aiConsent'
  import { AGENTS_TITLE, agentsFooter, agentsState, agentsSwitchOn, canSwitchAgents } from '../lib/logic/agents'
  import { conversationPhoto, personPhoto } from '../lib/logic/avatarViewer'
  import { memberCountText } from '../lib/logic/publicGroups'
  import { fold } from '../lib/logic/listSearch'
  import { isSelf, otherMembers, titleOf } from './rows'
  import { toJpeg, UnreadableImage } from './image'
  import PhotoViewer from './PhotoViewer.svelte'
  import QuickReactionsEditor from './QuickReactionsEditor.svelte'
  import EmojiPicker from './EmojiPicker.svelte'
  import { groupEmoji, removePictureLabel } from '../lib/logic/groupPicture'
  import { aboutLength, aboutSaveError, MAX_AI_INSTRUCTIONS, MAX_DESCRIPTION } from '../lib/logic/groupAbout'
  import {
    ACTION_TITLES, canChangeVisibility, group, leaveNeedsNewOwner, memberActions, newMemberRole, ownerCandidates, roleError, roleLabel, ROLE_TITLES,
    type MemberAction, type MemberRow, type Role,
  } from '../lib/logic/roles'
  import { VISIBILITY_HELP, VISIBILITY_LABEL, visibilityOf } from '../lib/logic/conversationKind'
  import { AI_MEMORY } from '../lib/logic/aiMemory'
  import AiMemoryPanel from './AiMemory.svelte'
  import SharedMedia from './SharedMedia.svelte'
  import { SHARED_TEXT } from '../lib/logic/sharedMedia'
  import Avatar from './Avatar.svelte'
  import Crowned from './Crowned.svelte'
  import Leaderboard from './Leaderboard.svelte'
  import { isKing } from '../lib/logic/reactionStats'
  import { OTHERS_STYLES_VALUE, othersStylesChoice, othersStylesOptions, type OthersStylesChoice } from '../lib/logic/settings'
  import { canInvite, canRespond, declineNeedsConfirmation, isOver } from '../lib/logic/bijou'
  import { bijouxRevision, bijouxSection, CONVERSATION_BIJOUX_TEXT } from '../lib/logic/conversationBijoux'
  import BijouRow from './BijouRow.svelte'
  import { router } from './router.svelte'
  import { MAX_MEMBER_TITLE, MAX_NICKNAME, memberName, nicknameError, nicknameProblem } from '../lib/logic/memberName'
  import { blockError, blockLabel, canBlock, unblockLabel } from '../lib/logic/blocking'
  import BlockConfirm from './BlockConfirm.svelte'

  let { session, conversationId, onClose }: { session: Session; conversationId: Uuid; onClose: () => void } = $props()

  const conversation = $derived(session.data.conversations[conversationId])
  const isAdmin = $derived(session.data.members[conversationId]?.[session.me.id]?.role === 'admin')
  const g = $derived(conversation ? group(conversation, session.data.members[conversationId] ?? {}, session.data.users, session.me.id) : null)
  const newRole = $derived(g ? newMemberRole(g) : null)
  /** My row first (#261), then the others in the roles' order. */
  const memberRows = $derived(g ? [...g.members.filter((row) => row.id === session.me.id), ...g.members.filter((row) => row.id !== session.me.id)] : [])
  /** My nickname and title in this group (#261): the sheet opened from my row. */
  let nicknameSheet = $state(false)
  let nicknameField = $state('')
  let titleField = $state('')
  let nicknameSaving = $state(false)
  let nicknameErrorText = $state('')
  // Counted in characters (code points), as the server: an emoji is one, not two UTF-16 units as `maxlength` counts.
  const nicknameTooLong = $derived([...nicknameField.trim()].length > MAX_NICKNAME)
  const titleTooLong = $derived([...titleField.trim()].length > MAX_MEMBER_TITLE)
  function openNickname() {
    const mine = session.data.members[conversationId]?.[session.me.id]
    nicknameField = mine?.nickname ?? ''
    titleField = mine?.title ?? ''
    nicknameErrorText = ''
    nicknameSheet = true
  }
  async function saveNickname(event: SubmitEvent) {
    event.preventDefault()
    const problem = nicknameProblem(nicknameField)
    if (problem) {
      nicknameErrorText = problem
      return
    }
    nicknameSaving = true
    nicknameErrorText = ''
    try {
      await session.setNickname(conversationId, nicknameField, titleField)
      nicknameSheet = false
    } catch (e) {
      nicknameErrorText = nicknameError(e)
    } finally {
      nicknameSaving = false
    }
  }
  const ROLES: Role[] = ['admin', 'member']
  // The member whose actions menu is open.
  let menuFor = $state<Uuid | null>(null)
  // The owner leaving while others stay picks who becomes owner first.
  let choosingOwner = $state(false)
  let confirming = $state<{ title: string; message: string; button: string; danger: boolean; run: () => Promise<void> } | null>(null)
  let busy = $state(false)
  let actionError = $state('')
  const fr = (n: number) => n.toLocaleString('fr-FR')
  /** The group text being edited, one at a time from its pencil. */
  let editing = $state<'description' | 'aiInstructions' | null>(null)
  let description = $state('')
  let aiInstructions = $state('')
  // What the editor opened with: only a field that changed is saved.
  let was: { description: string | null; ai_instructions: string | null } = { description: null, ai_instructions: null }
  let saving = $state(false)
  let error = $state('')
  const tooLong = $derived(editing === 'description' ? aboutLength(description) > MAX_DESCRIPTION : aboutLength(aiInstructions) > MAX_AI_INSTRUCTIONS)
  const visibility = $derived(conversation ? visibilityOf(conversation) : 'private')
  const canSwitchVisibility = $derived(g ? canChangeVisibility(g) : false)
  let savingVisibility = $state(false)
  let visibilityError = $state('')
  let viewingMemory = $state(false)
  let askingBackfill = $state(false)
  let savingMemory = $state(false)
  let memoryError = $state('')
  const agents = $derived(conversation ? agentsState(conversation, session.data.members[conversationId], session.me.id,
    (id) => session.data.users[id]?.display_name ?? '?') : null)
  const canAgents = $derived(conversation ? canSwitchAgents(conversation, session.data.members[conversationId], session.me.id) : false)
  let savingAgents = $state(false)
  /** The outside AI service and whether this group allowed it; null when the server's AI runs at home. */
  const cloud = $derived(conversation ? cloudAi(conversation, session.serverInfo) : null)
  let savingCloud = $state(false)
  let cloudError = $state('')
  let agentsError = $state('')
  /** False once the server said it has no leaderboard: no Classement button. */
  let leaderboardAvailable = $state(true)
  /** Loaded once here (and again when the crown moves), shown by the Classement page. */
  let board = $state<Board | null>(null)
  let boardOffline = $state(false)
  let muteMenu = $state(false)
  const MUTE_MENU: Record<MuteChoice, string> = { off: 'Activées', hours8: 'Silence pendant 8 heures', week: 'Silence pendant 1 semaine', always: 'Toujours en silence' }

  const isGroup = $derived(conversation?.kind === 'group')
  /** A Bijou's discussion: managed by the Bijou. */
  const bijouId = $derived(conversation?.bijou_id ?? null)
  const bijou = $derived(bijouId ? session.data.bijoux[bijouId] ?? null : null)
  /** « Inviter au Bijou » follows the Bijou's invite rights (public, organizer, or a guest where guests may invite), never a closed Bijou. */
  const mayInviteToBijou = $derived(!!bijou && canInvite(bijou, session.me.id))
  // The rights need the Bijou: asked for when it is not loaded.
  $effect(() => {
    if (bijouId && !bijou) void session.ensureBijou(bijouId)
  })
  const ownsBijou = $derived(!!bijouId && (bijou ? bijou.owner_id === session.me.id : conversation?.owner_user_id === session.me.id))
  /** The AI cannot be removed from a Bijou's discussion (it could not be added back). */
  const actionsFor = (row: MemberRow): MemberAction[] =>
    g ? memberActions(g, row).filter((a) => !(bijouId && a === 'remove' && row.user?.kind === 'bot')) : []
  const title = $derived(conversation ? titleOf(session.data, conversation, session.me.id) : '')
  // « Toi », the conversation with oneself, shows my own photo.
  const other = $derived(isGroup ? undefined : conversation && isSelf(session.data, conversation, session.me.id) ? session.me
    : otherMembers(session.data, conversationId, session.me.id)[0])
  /** Name, photo and description: a Bijou's discussion takes them from the Bijou. */
  const canEdit = $derived(isGroup && isAdmin && !bijouId)
  /** The AI instructions stay with the admins (the Bijou's organizers) everywhere. */
  const canEditAi = $derived(isGroup && isAdmin)
  /** The Bijou manages its discussion's visibility and new members' role. */
  const showVisibility = $derived(canSwitchVisibility && !bijouId)
  const showNewRole = $derived(isGroup && isAdmin && !!newRole && !bijouId)
  const photo = $derived(conversation ? conversationPhoto(isGroup, conversation.avatar_media_id, other) : null)
  /** A group's emoji without a photo: drawn, never opened large. */
  const emoji = $derived(isGroup && conversation ? groupEmoji(conversation) : null)
  /** « Retirer l’emoji » or « Retirer la photo »: either goes. */
  const removeLabel = $derived(isGroup && conversation ? removePictureLabel(conversation) : null)
  const panelTitle = $derived(isGroup ? 'Infos du groupe' : 'Infos')
  /** A sub-page in place of the main one: adding a member, the leaderboard, the quick reactions and their lists,
   * « Médias, liens et fichiers », all the Bijoux born here. */
  let page = $state<'main' | 'add' | 'leaderboard' | 'quick' | 'quickMine' | 'quickGroup' | 'shared' | 'bijoux'>('main')
  /** The photo shown large, and what screen readers call it. */
  let viewer = $state<{ mediaId: Uuid; label: string } | null>(null)
  let photoMenu = $state(false)
  let photoBusy = $state(false)
  let pickingEmoji = $state(false)
  let photoPicker = $state<HTMLInputElement>()
  let renaming = $state(false)
  let newTitle = $state('')
  let headError = $state('')
  let now = $state(new Date())
  const mutedUntil = $derived(session.data.members[conversationId]?.[session.me.id]?.muted_until)
  const mute = $derived(muteState(mutedUntil, now))
  // Against the clock of this very moment: `now` (refreshed each minute) is older than a mute just set.
  const muteOn = $derived((void now, muteSegment(mutedUntil, new Date())))
  let muteBusy = $state(false)
  let muteError = $state('')
  // Hidden while my settings are unknown (not loaded yet, a server older than them), or without a choice per
  // conversation (a server older than it).
  const showStyles = $derived(session.settings !== null && session.perConversationSettings)
  const stylesChoice = $derived(othersStylesChoice(session.settings, conversationId))
  let stylesError = $state('')
  let addQuery = $state('')
  let adding = $state<Uuid | null>(null)
  let addError = $state('')
  const addable = $derived.by(() => {
    const ids = new Set(Object.keys(session.data.members[conversationId] ?? {}))
    const query = fold(addQuery.trim())
    return addableUsers(Object.values(session.data.users), session.me.id, ids, session.blocked).filter((u) => !query || fold(u.display_name).includes(query))
  })

  $effect(() => {
    const timer = setInterval(() => (now = new Date()), 60_000)
    return () => clearInterval(timer)
  })

  $effect(() => {
    if (!isGroup) return
    void conversation?.king_user_id
    const id = conversationId
    session.leaderboard(id).then(
      (loaded) => {
        if (id !== conversationId) return
        if (loaded === null) leaderboardAvailable = false
        else {
          board = loaded
          boardOffline = false
        }
      },
      () => { if (id === conversationId) boardOffline = board === null },
    )
  })

  // « Bijoux » (spec 2026-11-20): the Bijoux born here that I see, asked when the infos open, again when one of them
  // changes (`bijou.changed`). Hidden while nothing came, when there are none, on any failure and on a 404 (an older
  // server): no loading state, no error.
  let bornHere = $state<Bijou[] | null>(null)
  const bijouxShown = $derived(bijouxSection(bornHere))
  const bornRevision = $derived(bijouxRevision(bornHere ?? [], session.bijouRevision))
  /** The revision of the list last asked for: a `bijou.changed` of one of them moves `bornRevision` away from it. */
  let askedRevision = 0
  let bijouxRequest = 0

  function loadBornHere() {
    const mine = ++bijouxRequest
    const id = conversationId
    askedRevision = bornRevision
    session.conversationBijoux(id).then(
      (list) => {
        if (mine !== bijouxRequest) return
        askedRevision = bijouxRevision(list, session.bijouRevision)
        bornHere = list
      },
      () => {
        if (mine !== bijouxRequest) return
        askedRevision = 0
        bornHere = null
      },
    )
  }

  $effect(() => {
    void conversationId
    untrack(loadBornHere)
  })
  $effect(() => {
    if (bornRevision !== askedRevision) untrack(loadBornHere)
  })
  // Gone meanwhile: back to the main page.
  $effect(() => {
    if (page === 'bijoux' && !bijouxShown) page = 'main'
  })

  /** A row opens the Bijou, as from the tab. */
  function openBijou(id: Uuid) {
    onClose()
    router.go(`/b/${id}`)
  }

  function key(event: KeyboardEvent) {
    if (event.key !== 'Escape') return
    dismiss()
  }

  function dismiss() {
    if (confirmingBlock) confirmingBlock = null
    else if (nicknameSheet) nicknameSheet = false
    else if (photoMenu) photoMenu = false
    else if (muteMenu) muteMenu = false
    else if (renaming) renaming = false
    else if (askingBackfill) askingBackfill = false
    else if (page === 'quickMine' || page === 'quickGroup') page = 'quick'
    else if (page !== 'main') page = 'main'
    else if (viewingMemory) viewingMemory = false
    else if (menuFor) menuFor = null
    else if (confirming) confirming = null
    else if (choosingOwner) choosingOwner = false
    else if (editing) editing = null
    else onClose()
  }

  /** On asks whether to read the history first; off asks for confirmation (the AI forgets everything). The box shows
   * what the server has until then. */
  function switchMemory(event: Event) {
    const box = event.currentTarget as HTMLInputElement
    const on = box.checked
    box.checked = !on
    memoryError = ''
    if (on) askingBackfill = true
    else confirming = { title: AI_MEMORY.disableMessage, message: '', button: AI_MEMORY.disableConfirm, danger: true, run: () => saveMemory(false, false) }
  }

  async function saveMemory(on: boolean, backfill: boolean) {
    askingBackfill = false
    savingMemory = true
    memoryError = ''
    try {
      await session.setAiMemory(conversationId, on, backfill)
    } catch (e) {
      memoryError = aboutSaveError(e)
    } finally {
      savingMemory = false
    }
  }

  async function act(run: () => Promise<void>) {
    menuFor = null
    confirming = null
    busy = true
    actionError = ''
    try {
      await run()
    } catch (e) {
      actionError = roleError(e)
    } finally {
      busy = false
    }
  }

  function perform(action: MemberAction, row: MemberRow) {
    menuFor = null
    switch (action) {
      case 'makeAdmin': return act(() => session.setMemberRole(conversationId, row.id, 'admin'))
      case 'removeAdmin': return act(() => session.setMemberRole(conversationId, row.id, 'member'))
      case 'remove': return act(() => session.removeMember(conversationId, row.id))
      case 'stepDown':
        confirming = { title: 'Ne plus être admin ?', message: 'Un autre admin pourra te nommer à nouveau.', button: 'Ne plus être admin', danger: true,
          run: () => session.setMemberRole(conversationId, session.me.id, 'member') }
        return
      case 'makeOwner':
        confirming = { title: `Nommer ${row.name} propriétaire ?`, message: `${row.name} deviendra propriétaire du groupe. Tu resteras admin.`,
          button: 'Nommer propriétaire', danger: false, run: () => session.transferOwner(conversationId, row.id) }
        return
    }
  }

  function leave() {
    if (bijouId) {
      // Closed, leaving only drops the membership: the answer stays as it is.
      const open = !bijou || canRespond(bijou)
      const organizer = !!bijou && declineNeedsConfirmation(bijou, session.me.id)
      confirming = {
        title: 'Quitter la discussion ?',
        message: !open ? '' : organizer ? 'Tu ne seras plus organisateur de ce Bijou.' : 'Ta réponse au Bijou passera à « Non ».',
        button: 'Quitter', danger: true, run: () => leaveBijou(),
      }
    } else if (g && leaveNeedsNewOwner(g)) choosingOwner = true
    else confirming = { title: 'Quitter ce groupe ?', message: '', button: 'Quitter', danger: true, run: () => session.leaveGroup(conversationId) }
  }

  /** Leaving a Bijou's discussion is answering « Non »; once the Bijou is closed, only the membership goes. */
  async function leaveBijou() {
    const current = bijou ?? (bijouId ? await session.refreshBijou(bijouId) : null)
    if (current && canRespond(current)) await session.respondBijou(current, 'declined')
    else await session.leaveGroup(conversationId)
  }

  function leaveTo(row: MemberRow) {
    confirming = { title: 'Quitter le groupe ?', message: `${row.name} deviendra propriétaire du groupe.`, button: 'Quitter', danger: true,
      run: () => session.leaveGroup(conversationId, row.id) }
  }

  function setNewRole(role: Role) {
    if (role !== newRole) void act(() => session.setNewMemberRole(conversationId, role))
  }

  function edit(field: 'description' | 'aiInstructions') {
    description = conversation?.description ?? ''
    aiInstructions = conversation?.ai_instructions ?? ''
    was = { description: conversation?.description ?? null, ai_instructions: conversation?.ai_instructions ?? null }
    error = ''
    editing = field
  }

  /** The outside AI box: allowing is asked again with what it means, withdrawing is saved at once. */
  function switchCloudAi(event: Event) {
    const box = event.currentTarget as HTMLInputElement
    const on = box.checked
    box.checked = !on
    cloudError = ''
    if (!cloud) return
    const service = cloud.service
    if (on) confirming = { ...cloudAiQuestion(service), danger: false, run: () => saveCloudAi(service.id) }
    else void saveCloudAi(null)
  }

  async function saveCloudAi(serviceId: string | null) {
    savingCloud = true
    cloudError = ''
    try {
      await session.setCloudAi(conversationId, serviceId)
    } catch (e) {
      // 400: the administrator changed the service meanwhile. The switch then names the new one.
      if (e instanceof ApiError && e.status === 400) void session.loadServerInfo()
      cloudError = aboutSaveError(e)
    } finally {
      savingCloud = false
    }
  }

  /** The agents box: saved at once; on failure it goes back to what the server has. */
  async function setAgents(event: Event) {
    const box = event.currentTarget as HTMLInputElement
    savingAgents = true
    agentsError = ''
    try {
      await session.setAgentsBlocked(conversationId, !box.checked)
    } catch (e) {
      agentsError = aboutSaveError(e)
      box.checked = agents ? agentsSwitchOn(agents) : true
    } finally {
      savingAgents = false
    }
  }

  /** Shown at once; a refused change goes back to the server's and says so. */
  async function setOthersStyles(choice: OthersStylesChoice) {
    stylesError = ''
    try {
      await session.saveShowOthersStylesIn(conversationId, OTHERS_STYLES_VALUE[choice])
    } catch {
      stylesError = 'Réglage non enregistré.'
    }
  }

  /** The admin's « Groupe public » box: saved at once; on failure it goes back to what the server has. */
  async function setVisibility(event: Event) {
    const box = event.currentTarget as HTMLInputElement
    savingVisibility = true
    visibilityError = ''
    try {
      await session.setVisibility(conversationId, box.checked ? 'public' : 'private')
    } catch (e) {
      visibilityError = aboutSaveError(e)
      box.checked = visibility === 'public'
    } finally {
      savingVisibility = false
    }
  }

  function startRenaming() {
    newTitle = conversation?.title ?? ''
    headError = ''
    renaming = true
  }

  async function rename(event: SubmitEvent) {
    event.preventDefault()
    const problem = groupTitleError(newTitle)
    if (problem) {
      headError = problem
      return
    }
    headError = ''
    try {
      if (newTitle.trim() !== conversation?.title) await session.renameGroup(conversationId, newTitle)
      renaming = false
    } catch (e) {
      headError = groupActionError(e, 'rename')
    }
  }

  async function changePhoto(run: () => Promise<void>, action: 'photo' | 'emoji' = 'photo') {
    photoMenu = false
    photoBusy = true
    headError = ''
    try {
      await run()
    } catch (e) {
      headError = e instanceof UnreadableImage ? 'Ce format d’image n’est pas pris en charge par ton navigateur.' : groupActionError(e, action)
    } finally {
      photoBusy = false
    }
  }

  function photoPicked() {
    const file = photoPicker?.files?.[0]
    if (photoPicker) photoPicker.value = ''
    if (file) void changePhoto(async () => session.setGroupPhoto(conversationId, await toJpeg(file)))
  }

  function emojiPicked(picked: string) {
    pickingEmoji = false
    void changePhoto(() => session.setGroupEmoji(conversationId, picked), 'emoji')
  }

  async function setMute(choice: MuteChoice) {
    muteMenu = false
    muteBusy = true
    muteError = ''
    try {
      await session.mute(conversationId, muteUntil(choice, new Date()))
    } catch (e) {
      muteError = groupActionError(e, 'mute')
    } finally {
      muteBusy = false
    }
  }

  async function add(user: User) {
    adding = user.id
    addError = ''
    try {
      await session.addMember(conversationId, user.id)
      page = 'main'
      addQuery = ''
    } catch (e) {
      addError = groupActionError(e, 'add')
    } finally {
      adding = null
    }
  }

  /** « Bloquer Max » or « Débloquer Max » (#3): a person who is not me, from a direct conversation or a member's menu. */
  const blockText = (user: User) => (session.blocked.has(user.id) ? unblockLabel(user.display_name) : blockLabel(user.display_name))
  let blockFailure = $state('')
  /** « Bloquer <nom> ? », asked before blocking (not before unblocking). */
  let confirmingBlock = $state<{ user: User; report: (message: string) => void } | null>(null)
  function toggleBlock(user: User, report: (message: string) => void) {
    menuFor = null
    if (session.blocked.has(user.id)) void setBlock(user, false, report)
    else confirmingBlock = { user, report }
  }
  async function setBlock(user: User, block: boolean, report: (message: string) => void) {
    busy = true
    report('')
    try {
      await session.setBlocked(user.id, block)
    } catch (e) {
      report(blockError(e, block))
    } finally {
      busy = false
    }
  }

  function openAdd() {
    addError = ''
    addQuery = ''
    page = 'add'
    void session.refreshDirectory().catch(() => {})
  }

  function show(mediaId: Uuid | null, label: string) {
    if (mediaId) viewer = { mediaId, label }
  }

  async function save() {
    saving = true
    error = ''
    try {
      await session.saveGroupAbout(conversationId, description, aiInstructions, was)
      editing = null
    } catch (e) {
      error = aboutSaveError(e)
    } finally {
      saving = false
    }
  }
</script>

<svelte:window onkeydown={key} onclick={(e) => {
  if ((e.target as Element).closest('.menu-anchor')) return
  menuFor = null
  photoMenu = false
  muteMenu = false
}} />

<div class="backdrop" role="presentation" onclick={(e) => e.target === e.currentTarget && dismiss()}>
  <div class="panel" class:tall={isGroup || page === 'shared'} role="dialog" aria-modal="true" aria-labelledby="group-info-title">
    <header>
      <h2 id="group-info-title">{panelTitle}</h2>
      <button class="close" onclick={onClose} aria-label="Fermer">✕</button>
    </header>
    <div class="body">
      {#if editing === 'description'}
        <p class="lead">Seuls les admins du groupe peuvent la modifier.</p>
        <div class="field-head">
          <label for="about-description">Description</label>
          <span class="counter" class:over={aboutLength(description) > MAX_DESCRIPTION}>{fr(aboutLength(description))}/{fr(MAX_DESCRIPTION)}</span>
        </div>
        <!-- svelte-ignore a11y_autofocus -->
        <textarea id="about-description" class="field" class:over={aboutLength(description) > MAX_DESCRIPTION}
          bind:value={description} rows="4" autofocus placeholder="Ex. : Les nouvelles de la famille, les photos des vacances…"></textarea>
        <p class="hint">À quoi sert ce groupe ? Tous les membres la voient, @ia aussi.</p>
        {#if error}<p class="error-text" role="alert">{error}</p>{/if}
        <div class="actions">
          <button type="button" class="button-plain" onclick={() => (editing = null)}>Annuler</button>
          <button type="button" class="button-primary" onclick={save} disabled={tooLong || saving}>Enregistrer</button>
        </div>
      {:else if editing === 'aiInstructions'}
        <p class="lead">Seuls les admins du groupe peuvent la modifier.</p>
        <div class="field-head">
          <label for="about-ai">Consigne de @ia</label>
          <span class="counter" class:over={aboutLength(aiInstructions) > MAX_AI_INSTRUCTIONS}>{fr(aboutLength(aiInstructions))}/{fr(MAX_AI_INSTRUCTIONS)}</span>
        </div>
        <!-- svelte-ignore a11y_autofocus -->
        <textarea id="about-ai" class="field" class:over={aboutLength(aiInstructions) > MAX_AI_INSTRUCTIONS}
          bind:value={aiInstructions} rows="8" autofocus placeholder="Ex. : Réponds en tutoyant, en trois phrases maximum."></textarea>
        <p class="hint">@ia la lit avant chaque réponse dans ce groupe. Tous les membres la voient.</p>
        {#if error}<p class="error-text" role="alert">{error}</p>{/if}
        <div class="actions">
          <button type="button" class="button-plain" onclick={() => (editing = null)}>Annuler</button>
          <button type="button" class="button-primary" onclick={save} disabled={tooLong || saving}>Enregistrer</button>
        </div>
      {:else if choosingOwner && g}
        <p class="lead">Avant de quitter le groupe, choisis qui en devient propriétaire.</p>
        <ul class="members">
          {#each ownerCandidates(g) as row (row.id)}
            <li>
              <button type="button" class="pick" onclick={() => leaveTo(row)} data-testid="newOwner.{row.id}">
                <Avatar name={row.name} mediaId={row.user?.avatar_media_id ?? null} size={32} />
                <span class="name">{row.name}</span>
                {#if roleLabel(g, row)}<span class="role">{roleLabel(g, row)}</span>{/if}
              </button>
            </li>
          {/each}
        </ul>
        <div class="actions">
          <button type="button" class="button-plain" onclick={() => (choosingOwner = false)}>Annuler</button>
        </div>
      {:else if viewingMemory}
        <AiMemoryPanel {session} {conversationId} onBack={() => (viewingMemory = false)} />
      {:else if page === 'add'}
        <div data-testid="add-member">
          <button type="button" class="button-plain back" onclick={() => (page = 'main')}>‹ {panelTitle}</button>
          <h3 class="page-title">{bijouId ? 'Inviter au Bijou' : 'Ajouter un membre'}</h3>
          <!-- svelte-ignore a11y_autofocus -->
          <input class="field search" type="search" placeholder="Rechercher" aria-label="Rechercher une personne" bind:value={addQuery} autofocus />
          {#if addError}<p class="error-text" role="alert">{addError}</p>{/if}
          <ul class="members">
            {#each addable as user (user.id)}
              <li>
                <button type="button" class="pick" onclick={() => add(user)} disabled={adding !== null} data-testid="add-member-user">
                  <Avatar name={user.display_name} mediaId={user.avatar_media_id} kind={user.kind === 'bot' ? 'bot' : 'person'} size={32} />
                  <span class="name">{user.display_name}</span>
                  {#if user.kind === 'bot'}<span class="tag">IA</span>{/if}
                  <span class="spacer"></span>
                  <span class="add-sign" aria-hidden="true">{adding === user.id ? '…' : '+'}</span>
                </button>
              </li>
            {:else}
              <li class="empty-row">{addQuery.trim() ? `Personne ne s’appelle « ${addQuery.trim()} ».` : 'Tout le monde est déjà dans le groupe.'}</li>
            {/each}
          </ul>
        </div>
      {:else if page === 'shared'}
        <SharedMedia {session} {conversationId} backLabel={panelTitle} onBack={() => (page = 'main')} />
      {:else if page === 'bijoux'}
        <div data-testid="info-bijoux-page">
          <button type="button" class="button-plain back" onclick={() => (page = 'main')}>‹ {panelTitle}</button>
          <h3 class="page-title">{CONVERSATION_BIJOUX_TEXT.title}</h3>
          <ul class="bijou-rows">
            {#each bornHere ?? [] as bijou (bijou.id)}
              <li><BijouRow {bijou} {now} past={isOver(bijou, now)} onSelect={openBijou} /></li>
            {/each}
          </ul>
        </div>
      {:else if page === 'leaderboard'}
        <div data-testid="leaderboard-page">
          <button type="button" class="button-plain back" onclick={() => (page = 'main')}>‹ {panelTitle}</button>
          <Leaderboard {session} {board} offline={boardOffline} />
        </div>
      {:else if page === 'quick'}
        <div data-testid="quick-hub">
          <button type="button" class="button-plain back" onclick={() => (page = 'main')}>‹ {panelTitle}</button>
          <h3 class="page-title">Réactions rapides</h3>
          <button type="button" class="nav-row" onclick={() => (page = 'quickMine')} data-testid="info-quick-mine">
            <span>Mes réactions rapides ici</span><span class="chevron" aria-hidden="true">›</span>
          </button>
          {#if isGroup && isAdmin}
            <button type="button" class="nav-row" onclick={() => (page = 'quickGroup')} data-testid="info-quick-group">
              <span>Réactions rapides du groupe</span><span class="chevron" aria-hidden="true">›</span>
            </button>
          {/if}
          <p class="hint">Les emojis du menu d’un message.</p>
        </div>
      {:else if page === 'quickMine' || page === 'quickGroup'}
        <div data-testid="quick-page">
          <button type="button" class="button-plain back" onclick={() => (page = 'quick')}>‹ Réactions rapides</button>
          <h3 class="page-title">{page === 'quickMine' ? 'Mes réactions rapides ici' : 'Réactions rapides du groupe'}</h3>
          <QuickReactionsEditor {session} {conversationId} scope={page === 'quickMine' ? 'mineIn' : 'group'} />
        </div>
      {:else}
        <div class="identity" data-testid="info-identity">
          <div class="photo-wrap">
            {#if canEdit}
              <span class="menu-anchor">
                <button type="button" class="photo editable" onclick={() => (photoMenu = !photoMenu)} disabled={photoBusy} aria-haspopup="menu" aria-expanded={photoMenu}
                  title="Changer la photo du groupe" aria-label="Photo du groupe" data-testid="info-photo">
                  <Avatar name={title} mediaId={photo} {emoji} kind="group" size={88} />
                  <span class="camera" aria-hidden="true">
                    <svg viewBox="0 0 24 24" width="15" height="15"><path fill="currentColor" d="M9 4.5 7.6 6.3H5A2 2 0 0 0 3 8.3v9.2a2 2 0 0 0 2 2h14a2 2 0 0 0 2-2V8.3a2 2 0 0 0-2-2h-2.6L15 4.5H9zm3 4.2a4.2 4.2 0 1 1 0 8.4 4.2 4.2 0 0 1 0-8.4zm0 1.8a2.4 2.4 0 1 0 0 4.8 2.4 2.4 0 0 0 0-4.8z"/></svg>
                  </span>
                </button>
                {#if photoMenu}
                  <div class="menu photo-menu" role="menu" data-testid="group-photo-menu">
                    {#if photo}
                      <button type="button" role="menuitem" onclick={() => { photoMenu = false; show(photo, `Photo de ${title}`) }} data-testid="group-photo-view">Voir la photo</button>
                    {/if}
                    <button type="button" role="menuitem" onclick={() => { photoMenu = false; photoPicker?.click() }} data-testid="group-photo-choose">Choisir une photo…</button>
                    <button type="button" role="menuitem" onclick={() => { photoMenu = false; pickingEmoji = true }} data-testid="group-emoji-choose">Choisir un emoji…</button>
                    {#if removeLabel}
                      <button type="button" role="menuitem" class="danger" onclick={() => changePhoto(() => session.removeGroupPicture(conversationId), emoji ? 'emoji' : 'photo')}
                        data-testid="group-photo-remove">{removeLabel}</button>
                    {/if}
                  </div>
                {/if}
              </span>
              <input bind:this={photoPicker} type="file" accept="image/*" hidden onchange={photoPicked} data-testid="group-photo-picker" />
            {:else if photo}
              <button type="button" class="photo" onclick={() => show(photo, isGroup ? `Photo de ${title}` : `Photo de profil de ${title}`)}
                aria-label="Voir la photo en grand" data-testid="info-photo">
                <Avatar name={title} mediaId={photo} kind={isGroup ? 'group' : other?.kind === 'bot' ? 'bot' : 'person'} size={88} />
              </button>
            {:else}
              <Avatar name={title} mediaId={null} {emoji} kind={isGroup ? 'group' : other?.kind === 'bot' ? 'bot' : 'person'} size={88} />
            {/if}
            {#if photoBusy}<span class="photo-busy" aria-label="Envoi de la photo…"></span>{/if}
          </div>
          {#if renaming}
            <form class="rename" onsubmit={rename}>
              <!-- svelte-ignore a11y_autofocus -->
              <input class="field" bind:value={newTitle} maxlength={MAX_GROUP_TITLE} aria-label="Nom du groupe" autofocus data-testid="group-title-field" />
              <div class="actions">
                <button type="button" class="button-plain" onclick={() => (renaming = false)}>Annuler</button>
                <button type="submit" class="button-primary" disabled={!newTitle.trim()}>Renommer</button>
              </div>
            </form>
          {:else}
            <p class="title-line">
              <span class="big-title" data-testid="info-title">{title}</span>
              {#if canEdit}
                <button type="button" class="pencil" onclick={startRenaming} title="Renommer le groupe" aria-label="Renommer le groupe" data-testid="group-rename">
                  <svg viewBox="0 0 24 24" width="15" height="15" aria-hidden="true"><path fill="currentColor" d="M3 17.25V21h3.75L17.81 9.94l-3.75-3.75L3 17.25zm17.71-10.21a1 1 0 0 0 0-1.41l-2.34-2.34a1 1 0 0 0-1.41 0l-1.83 1.83 3.75 3.75 1.83-1.83z"/></svg>
                </button>
              {/if}
            </p>
            {#if isGroup}<p class="count">{VISIBILITY_LABEL[visibility]} · {memberCountText(Object.keys(session.data.members[conversationId] ?? {}).length)}</p>{/if}
          {/if}
          {#if isGroup}
            {#if conversation?.description}
              <p class="description">
                <span data-testid="info-description">{conversation.description}</span>
                {#if canEdit}
                  <button type="button" class="pencil" onclick={() => edit('description')} title="Modifier la description" aria-label="Modifier la description" data-testid="info.editDescription">
                    <svg viewBox="0 0 24 24" width="14" height="14" aria-hidden="true"><path fill="currentColor" d="M3 17.25V21h3.75L17.81 9.94l-3.75-3.75L3 17.25zm17.71-10.21a1 1 0 0 0 0-1.41l-2.34-2.34a1 1 0 0 0-1.41 0l-1.83 1.83 3.75 3.75 1.83-1.83z"/></svg>
                  </button>
                {/if}
              </p>
            {:else if canEdit}
              <button type="button" class="button-plain add-text" onclick={() => edit('description')} data-testid="info.editDescription">Ajouter une description</button>
            {/if}
          {/if}
          {#if bijouId}
            <p class="hint managed">Le nom, la description et la photo viennent du Bijou.</p>
            <button type="button" class="button-plain see-bijou" onclick={() => { onClose(); router.go(`/b/${bijouId}`) }} data-testid="info-see-bijou">Voir le Bijou ›</button>
          {/if}
          {#if headError}<p class="error-text head-error" role="alert">{headError}</p>{/if}
          <div class="action-buttons">
            <span class="menu-anchor">
              <button type="button" class="action" onclick={() => (muteMenu = !muteMenu)} disabled={muteBusy} aria-haspopup="menu" aria-expanded={muteMenu} data-testid="info.action.mute">
                <svg viewBox="0 0 24 24" width="20" height="20" aria-hidden="true"><path fill="currentColor" d={mute.choice === 'off' ? 'M12 22a2 2 0 0 0 2-2h-4a2 2 0 0 0 2 2zm6-6V11c0-3.07-1.64-5.64-4.5-6.32V4a1.5 1.5 0 0 0-3 0v.68C7.63 5.36 6 7.92 6 11v5l-2 2v1h16v-1l-2-2z' : 'M20 18.69 7.84 6.14 5.27 3.49 4 4.76l2.8 2.8v.01A7.2 7.2 0 0 0 6 11v5l-2 2v1h13.73l2 2L21 19.72l-1-1.03zM12 22a2 2 0 0 0 2-2h-4a2 2 0 0 0 2 2zm6-7.32V11c0-3.08-1.64-5.64-4.5-6.32V4a1.5 1.5 0 0 0-3 0v.68c-.15.03-.29.08-.42.12L18 14.68z'} /></svg>
                <span>{mute.choice === 'off' ? 'Silence' : 'En silence'}</span>
              </button>
              {#if muteMenu}
                <div class="menu mute-menu" role="menu">
                  {#each MUTE_CHOICES as option (option.choice)}
                    <button type="button" role="menuitemradio" aria-checked={muteOn === option.choice} onclick={() => setMute(option.choice)}
                      data-testid="mute.{option.choice}">{MUTE_MENU[option.choice]}</button>
                  {/each}
                </div>
              {/if}
            </span>
            {#if isGroup && leaderboardAvailable}
              <button type="button" class="action" onclick={() => (page = 'leaderboard')} data-testid="info.action.leaderboard">
                <svg viewBox="0 0 24 24" width="20" height="20" aria-hidden="true"><path fill="currentColor" d="M19 5h-2V3H7v2H5a2 2 0 0 0-2 2v1c0 2.55 1.92 4.63 4.39 4.94A5.01 5.01 0 0 0 11 15.9V19H7v2h10v-2h-4v-3.1a5.01 5.01 0 0 0 3.61-2.96C19.08 12.63 21 10.55 21 8V7a2 2 0 0 0-2-2zM5 8V7h2v3.82A3 3 0 0 1 5 8zm14 0a3 3 0 0 1-2 2.82V7h2v1z"/></svg>
                <span>Classement</span>
              </button>
            {/if}
            {#if isGroup && (bijouId ? mayInviteToBijou : isAdmin)}
              <button type="button" class="action" onclick={openAdd} disabled={busy} data-testid="info.action.add">
                <svg viewBox="0 0 24 24" width="20" height="20" aria-hidden="true"><path fill="currentColor" d="M15 12a4 4 0 1 0-4-4 4 4 0 0 0 4 4zm-9-2V7H4v3H1v2h3v3h2v-3h3v-2H6zm9 4c-2.67 0-8 1.34-8 4v2h16v-2c0-2.66-5.33-4-8-4z"/></svg>
                <span data-testid="add-member-button">{bijouId ? 'Inviter' : 'Ajouter'}</span>
              </button>
            {/if}
          </div>
          {#if mute.choice === 'until'}<p class="hint" data-testid="mute-state">En silence {mute.label.replace(/^J/, 'j')}.</p>
          {:else if mute.choice === 'always'}<p class="hint" data-testid="mute-state">En silence : {mute.label}</p>{/if}
          {#if muteError}<p class="error-text head-error" role="alert">{muteError}</p>{/if}
        </div>
        {@const showInstructions = isGroup && (!!conversation?.ai_instructions || canEditAi)}
        {@const showMemory = isGroup && conversation?.ai_memory_enabled !== undefined && (isAdmin || !!conversation?.ai_memory_enabled)}
        <section>
          <button type="button" class="nav-row" onclick={() => (page = 'shared')} data-testid="info-shared">
            <span>{SHARED_TEXT.row}</span><span class="chevron" aria-hidden="true">›</span>
          </button>
        </section>
        {#if bijouxShown}
          <section data-testid="info-bijoux">
            <h3>{CONVERSATION_BIJOUX_TEXT.title}</h3>
            <ul class="bijou-rows">
              {#each bijouxShown.rows as bijou (bijou.id)}
                <li><BijouRow {bijou} {now} past={isOver(bijou, now)} onSelect={openBijou} /></li>
              {/each}
            </ul>
            {#if bijouxShown.seeAll}
              <button type="button" class="nav-row" onclick={() => (page = 'bijoux')} data-testid="info-bijoux-all">
                <span>{bijouxShown.seeAll}</span><span class="chevron" aria-hidden="true">›</span>
              </button>
            {/if}
          </section>
        {/if}
        {#if showInstructions || showMemory || agents || cloud}
          <section data-testid="info-ai">
            <h3>IA</h3>
            {#if showInstructions}
              {#if conversation?.ai_instructions}
                <div class="instructions">
                  <div>
                    <p class="caption">Consigne de @ia</p>
                    <p>{conversation.ai_instructions}</p>
                  </div>
                  {#if canEditAi}
                    <button type="button" class="pencil" onclick={() => edit('aiInstructions')} title="Modifier la consigne" aria-label="Modifier la consigne" data-testid="info.editAiInstructions">
                      <svg viewBox="0 0 24 24" width="14" height="14" aria-hidden="true"><path fill="currentColor" d="M3 17.25V21h3.75L17.81 9.94l-3.75-3.75L3 17.25zm17.71-10.21a1 1 0 0 0 0-1.41l-2.34-2.34a1 1 0 0 0-1.41 0l-1.83 1.83 3.75 3.75 1.83-1.83z"/></svg>
                    </button>
                  {/if}
                </div>
              {:else}
                <button type="button" class="button-plain add-text left" onclick={() => edit('aiInstructions')} data-testid="info.editAiInstructions">Ajouter une consigne</button>
              {/if}
            {/if}
            {#if showMemory && conversation}
              <div data-testid="group-ai-memory">
                {#if isAdmin}
                  <label class="toggle">
                    <input type="checkbox" checked={conversation.ai_memory_enabled} onchange={switchMemory} disabled={savingMemory} data-testid="ai-memory-toggle" />
                    {AI_MEMORY.title}
                  </label>
                {/if}
                {#if conversation.ai_memory_enabled}
                  <button type="button" class="nav-row" onclick={() => (viewingMemory = true)} data-testid="ai-memory-open">
                    <span>{AI_MEMORY.row}</span><span class="chevron" aria-hidden="true">›</span>
                  </button>
                {/if}
                {#if isAdmin}<p class="hint" data-testid="ai-memory-help">{AI_MEMORY.help}</p>{/if}
                {#if memoryError}<p class="error-text" role="alert">{memoryError}</p>{/if}
              </div>
            {/if}
            {#if cloud}
              <div data-testid="info-cloud-ai">
                {#if isGroup && isAdmin}
                  <label class="toggle">
                    <input type="checkbox" checked={cloud.allowed} onchange={switchCloudAi} disabled={savingCloud} data-testid="cloud-ai-toggle" />
                    {cloudAiTitle(cloud.service)}
                  </label>
                {:else if isGroup}
                  <p class="state-row"><span>{cloudAiTitle(cloud.service)}</span><span class="state">{cloud.allowed ? 'Autorisée' : 'Non autorisée'}</span></p>
                {/if}
                <p class="hint" data-testid="cloud-ai-hint">{cloudAiHint(cloud, isGroup, isAdmin)}</p>
                {#if cloudError}<p class="error-text" role="alert">{cloudError}</p>{/if}
              </div>
            {/if}
            {#if agents}
              {@const footer = agentsFooter(agents, isGroup, canAgents, title, !!conversation && isSelf(session.data, conversation, session.me.id))}
              {#if canAgents}
                <label class="toggle">
                  <input type="checkbox" checked={agentsSwitchOn(agents)} onchange={setAgents} disabled={savingAgents} data-testid="info.agents" />
                  {AGENTS_TITLE}
                </label>
              {:else}
                <p class="state-row" data-testid="info.agents"><span>{AGENTS_TITLE}</span><span class="state">{agents.kind === 'allowed' ? 'Autorisés' : 'Bloqués'}</span></p>
              {/if}
              {#if footer}<p class="hint" data-testid="info.agents.footer">{footer}</p>{/if}
              {#if agentsError}<p class="error-text" role="alert">{agentsError}</p>{/if}
            {/if}
          </section>
        {/if}
        {#if showVisibility || showNewRole || session.quick || showStyles}
          <section data-testid="group-visibility">
            <h3>{isGroup ? 'Groupe' : 'Conversation'}</h3>
            {#if showVisibility}
              <label class="toggle">
                <input type="checkbox" checked={visibility === 'public'} onchange={setVisibility} disabled={savingVisibility} data-testid="group-public-toggle" />
                Groupe public
              </label>
              <p class="hint">{VISIBILITY_HELP[visibility]}</p>
              {#if visibilityError}<p class="error-text" role="alert">{visibilityError}</p>{/if}
            {/if}
            {#if showNewRole && newRole}
              <div class="role-row">
                <span class="row-label">Rôle des nouveaux membres</span>
                <div class="segmented" role="radiogroup" aria-label="Rôle des nouveaux membres" data-testid="newMemberRole">
                  {#each ROLES as role (role)}
                    <button type="button" role="radio" aria-checked={newRole === role} class:on={newRole === role} disabled={busy}
                      onclick={() => setNewRole(role)} data-testid="newMemberRole.{role}">{ROLE_TITLES[role]}</button>
                  {/each}
                </div>
              </div>
              <p class="hint">Rôle donné aux personnes ajoutées au groupe. Les IA restent membres.</p>
            {/if}
            {#if session.quick}
              <button type="button" class="nav-row" onclick={() => (page = 'quick')} data-testid="info.quickReactions">
                <span>Réactions rapides</span><span class="chevron" aria-hidden="true">›</span>
              </button>
            {/if}
            {#if showStyles}
              <div class="role-row styles-row" data-testid="info-others-styles">
                <label for="others-styles" class="row-label">Styles des autres</label>
                <!-- A function binding: a refused change puts the choice back even when it comes before a render. -->
                <select id="others-styles" bind:value={() => stylesChoice, (choice) => void setOthersStyles(choice)} data-testid="info-others-styles-choice">
                  {#each othersStylesOptions(session.showOthersStyles) as option (option.choice)}
                    <option value={option.choice}>{option.label}</option>
                  {/each}
                </select>
              </div>
              <p class="hint">Les couleurs et la police que les autres choisissent pour leurs bulles. Personne d'autre ne voit ce choix.</p>
              {#if stylesError}<p class="error-text" role="alert">{stylesError}</p>{/if}
            {/if}
          </section>
        {/if}
        {#if !isGroup && other && canBlock(other, session.me.id)}
          {@const person = other}
          <section>
            <button type="button" class="button-plain block-person" onclick={() => toggleBlock(person, (m) => (blockFailure = m))} disabled={busy} data-testid="info-block">{blockText(person)}</button>
            {#if blockFailure}<p class="error-text" role="alert">{blockFailure}</p>{/if}
          </section>
        {/if}
        {#if g && g.conversation.kind === 'group'}
          <section class="members-section">
            <h3>{memberCountText(g.members.length)}</h3>
            {#if actionError}<p class="error-text" role="alert">{actionError}</p>{/if}
            <ul class="members">
              {#each memberRows as row (row.id)}
                {@const actions = actionsFor(row)}
                {@const memberPhoto = personPhoto(row.user)}
                {@const blockable = canBlock(row.user, session.me.id) ? row.user : undefined}
                <li oncontextmenu={(e) => { if (actions.length || blockable) { e.preventDefault(); menuFor = row.id } }}>
                  <Crowned king={isKing(conversation, row.id)} size={32}>
                    {#if memberPhoto}
                      <button type="button" class="photo" onclick={() => show(memberPhoto, `Photo de profil de ${row.name}`)} aria-label="Voir la photo de {row.name}">
                        <Avatar name={row.name} mediaId={memberPhoto} size={32} />
                      </button>
                    {:else}
                      <Avatar name={row.name} mediaId={null} kind={row.user?.kind === 'bot' ? 'bot' : 'person'} size={32} />
                    {/if}
                  </Crowned>
                  {#if row.id === session.me.id}
                    {@const mine = memberName(row.name, row.member.nickname ?? null, row.member.title ?? null)}
                    {@const label = [mine.real ? mine.primary : null, mine.title].filter(Boolean).join(' · ')}
                    <button type="button" class="who self" onclick={openNickname} data-testid="info-nickname">
                      <span class="name">{row.name} (toi)</span>
                      <span class="sub" class:add={!label}>{label || 'Ajouter un surnom ou un titre'}</span>
                    </button>
                  {:else}
                    {@const shown = memberName(row.name, row.member.nickname ?? null, row.member.title ?? null)}
                    <span class="who">
                      <span class="name">{shown.primary}</span>
                      {#if shown.memberSubtitle}<span class="sub">{shown.memberSubtitle}</span>{/if}
                    </span>
                  {/if}
                  {#if row.user?.kind === 'bot'}<span class="tag">IA</span>{/if}
                  <span class="spacer"></span>
                  {#if roleLabel(g, row)}<span class="role">{roleLabel(g, row)}</span>{/if}
                  {#if actions.length || blockable}
                    <span class="menu-anchor">
                      <button type="button" class="more" aria-label="Actions pour {row.name}" aria-haspopup="menu" aria-expanded={menuFor === row.id}
                        disabled={busy} onclick={() => (menuFor = menuFor === row.id ? null : row.id)} data-testid="member.{row.id}.menu">⋯</button>
                      {#if menuFor === row.id}
                        <div class="menu" role="menu">
                          {#each actions as action (action)}
                            <button type="button" role="menuitem" class:danger={action === 'remove'} onclick={() => perform(action, row)}
                              data-testid="member.{row.id}.{action}">{ACTION_TITLES[action]}</button>
                          {/each}
                          {#if blockable}
                            {@const person = blockable}
                            <button type="button" role="menuitem" class="danger" onclick={() => toggleBlock(person, (m) => (actionError = m))}
                              data-testid="member.{row.id}.block">{blockText(person)}</button>
                          {/if}
                        </div>
                      {/if}
                    </span>
                  {/if}
                </li>
              {/each}
            </ul>
            {#if g.members.some((row) => actionsFor(row).some((a) => a !== 'remove'))}
              <p class="hint">Clic droit ou ⋯ sur un membre pour changer son rôle.</p>
            {/if}
          </section>
          {#if !ownsBijou}
            <button type="button" class="button-plain leave" onclick={leave} disabled={busy} data-testid="info-leave">{bijouId ? 'Quitter la discussion' : 'Quitter le groupe'}</button>
          {/if}
        {/if}
      {/if}
      {#if askingBackfill}
        <div class="confirm" role="alertdialog" aria-labelledby="backfill-title">
          <p id="backfill-title" class="confirm-title">{AI_MEMORY.backfillQuestion}</p>
          <div class="actions">
            <button type="button" class="button-plain" onclick={() => (askingBackfill = false)}>{AI_MEMORY.cancel}</button>
            <button type="button" class="button-plain" onclick={() => saveMemory(true, false)}>{AI_MEMORY.startNow}</button>
            <button type="button" class="button-primary" onclick={() => saveMemory(true, true)}>{AI_MEMORY.readHistory}</button>
          </div>
        </div>
      {/if}
      {#if confirming}
        <div class="confirm" role="alertdialog" aria-labelledby="confirm-title">
          <p id="confirm-title" class="confirm-title">{confirming.title}</p>
          {#if confirming.message}<p class="confirm-message">{confirming.message}</p>{/if}
          <div class="actions">
            <button type="button" class="button-plain" onclick={() => (confirming = null)}>Annuler</button>
            <button type="button" class="button-primary" class:danger={confirming.danger} onclick={() => confirming && act(confirming.run)}>{confirming.button}</button>
          </div>
        </div>
      {/if}
    </div>
  </div>
</div>

{#if nicknameSheet}
  <!-- My nickname and title (#261): a dialog over the info panel, as the other dialogs (backdrop, centered card). -->
  <div class="backdrop sheet-backdrop" role="presentation" onclick={(e) => e.target === e.currentTarget && (nicknameSheet = false)}>
    <div class="panel sheet" role="dialog" aria-modal="true" aria-labelledby="nickname-title" data-testid="nickname-sheet">
      <form onsubmit={saveNickname}>
        <h2 id="nickname-title">Toi dans « {title} »</h2>
        <div class="field-head">
          <label for="nickname-field">Surnom</label>
          <span class="counter" class:over={nicknameTooLong}>{[...nicknameField.trim()].length}/{MAX_NICKNAME}</span>
        </div>
        <!-- svelte-ignore a11y_autofocus -->
        <input id="nickname-field" class="field" bind:value={nicknameField} class:over={nicknameTooLong} aria-invalid={nicknameTooLong} autocomplete="off" autofocus placeholder={session.me.display_name} />
        <div class="field-head">
          <label for="title-field">Titre</label>
          <span class="counter" class:over={titleTooLong}>{[...titleField.trim()].length}/{MAX_MEMBER_TITLE}</span>
        </div>
        <input id="title-field" class="field" bind:value={titleField} class:over={titleTooLong} aria-invalid={titleTooLong} autocomplete="off" placeholder="Ex. : Maman d’Albert" />
        {#if nicknameErrorText}<p class="error-text" role="alert">{nicknameErrorText}</p>{/if}
        <div class="actions">
          <button type="button" class="button-plain" onclick={() => (nicknameSheet = false)}>Annuler</button>
          <button type="submit" class="button-primary" disabled={nicknameSaving || nicknameTooLong || titleTooLong}>Enregistrer</button>
        </div>
      </form>
    </div>
  </div>
{/if}

{#if viewer}<PhotoViewer mediaId={viewer.mediaId} date={new Date()} label={viewer.label} onClose={() => (viewer = null)} />{/if}
{#if pickingEmoji}<EmojiPicker onClose={() => (pickingEmoji = false)} onPick={emojiPicked} />{/if}
{#if confirmingBlock}
  {@const asked = confirmingBlock}
  <BlockConfirm name={asked.user.display_name} onCancel={() => (confirmingBlock = null)}
    onConfirm={() => { void setBlock(asked.user, true, asked.report); confirmingBlock = null }} />
{/if}

<style>
  .backdrop { position: fixed; inset: 0; z-index: 20; background: rgb(0 0 0 / 0.35); display: grid; place-items: center; padding: 16px; }
  /* A group: one height for every page of the panel, going to a sub-page does not make it jump. Also
     « Médias, liens et fichiers »: its pages fill in as they load. */
  .panel.tall { height: min(780px, calc(100vh - 32px)); }
  .body > section:last-child { border-bottom: 0; margin-bottom: 0; }
  .panel { background: var(--bg); border-radius: 14px; box-shadow: var(--shadow); width: min(560px, 100%); max-height: calc(100vh - 32px); display: flex; flex-direction: column; border: 1px solid var(--border); }
  header { display: flex; align-items: center; justify-content: space-between; padding: 14px 20px; border-bottom: 1px solid var(--border); }
  h2 { margin: 0; font-size: 1.1em; }
  .close { border: 0; background: none; color: var(--meta); font-size: 1.1em; border-radius: 8px; padding: 4px 8px; }
  .close:hover { background: var(--hover); }
  .body { overflow-y: auto; padding: 16px 20px 20px; }
  section { padding-bottom: 14px; margin-bottom: 14px; border-bottom: 1px solid var(--border); }
  h3 { margin: 0 0 6px; font-size: 0.78em; font-weight: 600; text-transform: uppercase; letter-spacing: 0.04em; color: var(--meta); }
  section p { white-space: pre-wrap; margin: 0; line-height: 1.45; }
  .lead { margin: 0 0 16px; color: var(--meta); font-size: 0.93em; }
  .field-head { display: flex; align-items: baseline; justify-content: space-between; margin-bottom: 6px; }
  label { font-weight: 600; }
  .counter { color: var(--meta); font-size: 0.85em; font-variant-numeric: tabular-nums; }
  .counter.over { color: var(--failure); font-weight: 600; }
  textarea { display: block; resize: vertical; line-height: 1.45; }
  textarea::placeholder { color: var(--meta); opacity: 0.7; }
  textarea.over, textarea.over:focus { outline: 2px solid var(--failure); outline-offset: -1px; }
  .hint { margin: 6px 0 18px; color: var(--meta); font-size: 0.85em; }
  section .hint { margin: 4px 0 0; }
  .toggle { display: flex; align-items: center; gap: 8px; margin-top: 10px; font-weight: 500; cursor: pointer; width: fit-content; }
  .toggle input { width: 16px; height: 16px; margin: 0; accent-color: var(--brand); }
  section .error-text { margin: 8px 0 0; }
  .error-text { margin: -6px 0 12px; }
  .actions { display: flex; justify-content: flex-end; gap: 8px; }
  .members-section { margin-top: 14px; }
  .members { list-style: none; margin: 0; padding: 0; }
  .members li { display: flex; align-items: center; gap: 10px; min-height: 44px; border-radius: 8px; padding: 0 4px; }
  .members li:hover { background: var(--hover); }
  .name { font-weight: 500; }
  /* A member's name and, under it, `@real name · title` (#261); mine opens the nickname sheet. */
  .who { display: flex; flex-direction: column; min-width: 0; padding: 4px 0; line-height: 1.25; text-align: left; overflow-wrap: anywhere; }
  .who.self { border: 0; background: none; color: inherit; font: inherit; cursor: pointer; border-radius: 6px; }
  .who.self:hover .sub.add { text-decoration: underline; }
  .sub { color: var(--meta); font-size: 0.85em; }
  .sub.add { color: var(--accent); }
  .sheet-backdrop { z-index: 21; }
  .sheet { width: min(400px, 100%); padding: 18px 20px 16px; }
  .sheet h2 { margin: 0 0 6px; }
  .sheet .field-head { margin: 12px 0 4px; }
  .sheet label { font-size: 0.9em; }
  .sheet input.over, .sheet input.over:focus { outline: 2px solid var(--failure); outline-offset: -1px; }
  .sheet .error-text { margin: 10px 0 0; }
  .sheet .actions { margin-top: 18px; }
  .spacer { flex: 1; }
  .tag { font-size: 0.72em; font-weight: 600; padding: 1px 6px; border-radius: 999px; color: var(--brand); background: color-mix(in srgb, var(--brand) 15%, transparent); }
  .role { color: var(--meta); font-size: 0.85em; }
  .menu-anchor { position: relative; }
  .more { border: 0; background: none; color: var(--meta); font-size: 1.2em; line-height: 1; border-radius: 8px; padding: 4px 8px; }
  .more:hover { background: color-mix(in srgb, var(--meta) 15%, transparent); }
  .menu { position: absolute; right: 0; top: calc(100% + 4px); z-index: 2; min-width: 220px; display: flex; flex-direction: column; padding: 6px;
    background: var(--bg); border: 1px solid var(--border); border-radius: 10px; box-shadow: var(--shadow); }
  .menu button { border: 0; background: none; text-align: left; padding: 8px 10px; border-radius: 6px; color: inherit; }
  .menu button:hover { background: var(--hover); }
  .menu button.danger, .leave, .block-person { color: var(--failure); }
  .block-person { font-weight: 500; margin-left: -8px; }
  .segmented { display: inline-flex; gap: 2px; padding: 2px; border-radius: 9px; background: var(--hover); border: 1px solid var(--border); }
  .segmented button { border: 0; background: none; min-width: 96px; padding: 6px 16px; border-radius: 7px; font-weight: 500; color: var(--meta); }
  .segmented button:hover:not(.on) { color: var(--text); }
  .segmented button.on { background: var(--bg); color: var(--text); box-shadow: 0 1px 3px rgb(0 0 0 / 0.14); }
  .segmented button:disabled { cursor: default; }
  /* Dark: the chosen segment is lighter than the track, as on iOS. */
  @media (prefers-color-scheme: dark) {
    .segmented button.on { background: color-mix(in srgb, var(--text) 24%, var(--bg)); }
  }
  .leave { font-weight: 500; margin-left: -8px; }
  .pick { display: flex; align-items: center; gap: 10px; width: 100%; border: 0; background: none; padding: 6px 4px; border-radius: 8px; color: inherit; text-align: left; }
  .pick:hover { background: var(--hover); }
  .confirm { position: sticky; bottom: 0; margin-top: 12px; padding: 14px 16px; border: 1px solid var(--border); border-radius: 12px; background: var(--bg); box-shadow: var(--shadow); }
  .confirm-title { margin: 0 0 4px; font-weight: 600; }
  .confirm-message { margin: 0 0 12px; color: var(--meta); }
  .button-primary.danger { background: var(--failure); border-color: var(--failure); }
  /* The conversation's identity, centred above the sections. */
  .identity { display: flex; flex-direction: column; align-items: center; text-align: center; padding: 6px 0 18px; margin-bottom: 14px; border-bottom: 1px solid var(--border); }
  .photo-wrap { position: relative; display: grid; }
  .photo { border: 0; padding: 0; background: none; border-radius: 50%; display: grid; flex: none; cursor: zoom-in; }
  .photo:hover { filter: brightness(0.92); }
  .photo:focus-visible { outline: 2px solid var(--brand); outline-offset: 2px; }
  .photo-busy { position: absolute; inset: 0; border-radius: 50%; background: rgb(0 0 0 / 0.35); }
  .photo-busy::after { content: ''; position: absolute; inset: 34%; border-radius: 50%; border: 3px solid rgb(255 255 255 / 0.4); border-top-color: #fff; animation: spin 0.8s linear infinite; }
  @keyframes spin { to { transform: rotate(360deg); } }
  .photo.editable { position: relative; cursor: pointer; }
  .photo:disabled { cursor: default; }
  .camera { position: absolute; right: -2px; bottom: -2px; width: 30px; height: 30px; border-radius: 50%; border: 2px solid var(--bg); background: var(--brand); color: #fff; display: grid; place-items: center; box-shadow: 0 1px 4px rgb(0 0 0 / 0.2); }
  .photo.editable:hover .camera { background: color-mix(in srgb, var(--brand) 85%, #000); }
  .description { display: flex; align-items: flex-start; justify-content: center; gap: 4px; margin: 8px 0 0; max-width: 440px; white-space: pre-wrap; line-height: 1.45; }
  .add-text { margin-top: 6px; color: var(--accent); font-weight: 500; }
  .add-text.left { margin: 0 0 0 -8px; }
  .action-buttons { display: flex; justify-content: center; gap: 8px; width: min(380px, 100%); margin-top: 16px; }
  .action-buttons > .menu-anchor { flex: 1; display: flex; }
  .action { flex: 1; display: flex; flex-direction: column; align-items: center; gap: 4px; min-height: 58px; justify-content: center; border: 1px solid var(--border); border-radius: 12px;
    background: var(--hover); color: var(--accent); font-size: 0.82em; font-weight: 500; padding: 6px 4px; }
  .action:hover:not(:disabled) { background: color-mix(in srgb, var(--accent) 10%, var(--hover)); }
  .action:disabled { opacity: 0.6; cursor: default; }
  .mute-menu { left: 0; right: auto; min-width: 250px; }
  .mute-menu button { display: flex; justify-content: space-between; gap: 16px; white-space: nowrap; }
  .mute-menu button[aria-checked='true']::after { content: '✓'; color: var(--accent); font-weight: 600; }
  .instructions { display: flex; align-items: flex-start; gap: 8px; justify-content: space-between; margin-bottom: 4px; }
  .caption { color: var(--meta); font-size: 0.82em; margin-bottom: 2px; }
  .state-row { display: flex; justify-content: space-between; font-weight: 500; margin-top: 10px; }
  .state { color: var(--meta); font-weight: 400; }
  .role-row { display: flex; align-items: center; justify-content: space-between; gap: 12px; flex-wrap: wrap; margin-top: 12px; }
  section .nav-row { margin-top: 8px; }
  .photo-menu { left: 0; right: auto; text-align: left; }
  .title-line { display: flex; align-items: center; gap: 4px; margin: 12px 0 0; max-width: 100%; }
  .big-title { font-size: 1.3em; font-weight: 650; overflow-wrap: anywhere; }
  .pencil { flex: none; border: 0; background: none; color: var(--meta); width: 28px; height: 28px; border-radius: 8px; display: grid; place-items: center; padding: 0; }
  .pencil:hover { background: var(--hover); color: var(--text); }
  .count { margin: 2px 0 0; color: var(--meta); font-size: 0.9em; }
  .rename { width: min(360px, 100%); margin-top: 12px; display: grid; gap: 8px; }
  .rename .field { text-align: center; font-weight: 600; }
  .rename .actions { justify-content: center; }
  .head-error { margin: 8px 0 0; }
  .row-label { font-weight: 500; }
  .styles-row { margin-top: 8px; }
  .styles-row select { font: inherit; color: inherit; max-width: 100%; padding: 6px 10px; border: 1px solid var(--border); border-radius: 8px; background: var(--bg); }
  .styles-row select:focus-visible { outline: 2px solid var(--brand); outline-offset: -1px; }
  .nav-row { display: flex; align-items: center; justify-content: space-between; width: calc(100% + 8px); margin-left: -4px; min-height: 40px; padding: 0 4px; border: 0; border-radius: 8px; background: none; color: inherit; text-align: left; font-weight: 500; }
  .nav-row:hover { background: var(--hover); }
  .chevron { color: var(--meta); font-size: 1.3em; line-height: 1; }
  .back { margin: 0 0 8px -8px; font-weight: 500; }
  .page-title { margin: 0 0 12px; font-size: 1em; font-weight: 600; text-transform: none; letter-spacing: 0; color: var(--text); }
  .search { margin-bottom: 8px; padding: 7px 10px; }
  .pick:disabled { cursor: default; opacity: 0.6; }
  .add-sign { color: var(--accent); font-size: 1.3em; font-weight: 500; width: 24px; text-align: center; }
  .empty-row { padding: 14px 4px; color: var(--meta); font-size: 0.93em; }
  .members li.empty-row:hover { background: none; }
  .managed { margin: 2px 0 0; text-align: center; }
  .see-bijou { margin-top: 4px; font-weight: 600; }
  /* « Bijoux » (spec 2026-11-20): the tab's rows, their thumbnail lined up with the section's text. */
  .bijou-rows { list-style: none; margin: 0 -8px 0 -12px; padding: 0; }
</style>
