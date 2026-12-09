import './style.css'

type Lang = 'ru' | 'uz'

interface Club {
  name: string; address: string | null; phone: string | null; email: string | null; telegram: string | null; instagram: string | null
  hoursRu: string | null; hoursUz: string | null; mapUrl: string | null; appStoreUrl: string | null; googlePlayUrl: string | null
}
interface Plan { id: string; name: string; description: string | null; type: 'Unlimited' | 'LimitedVisits'; durationDays: number; visitLimit: number | null; price: number }
interface Trainer { id: string; firstName: string; lastName: string; specialization: string | null; bio: string | null; experienceYears: number | null; photoUrl: string | null }
interface Banner { id: string; title: string; description: string | null; coverUrl: string | null }

const texts = {
  ru: {
    navLabel: 'Разделы', navPlans: 'Абонементы', navTrainers: 'Тренеры', navApp: 'Приложение', navContacts: 'Контакты',
    heroEyebrow: 'Фитнес-клуб', heroTitle: 'Тренируйтесь с Fitness Formula',
    heroLead: 'Абонемент, пропуск в клуб и тренер — в одном приложении. Покажите QR-код на входе или проходите через турникет по лицу.',
    heroPlans: 'Выбрать абонемент', heroApp: 'Приложение клуба', passTitle: 'QR-пропуск', passHint: 'Покажите на ресепшн',
    promosTitle: 'Акции', plansTitle: 'Абонементы',
    plansLead: 'Оформите на ресепшн или отправьте заявку в приложении — администратор подтвердит её при оплате.',
    trainersTitle: 'Тренеры', trainersLead: 'Выберите тренера в приложении и отправьте ему заявку.',
    appTitle: 'Приложение клуба', appLead: 'Всё, что нужно для тренировок, — в телефоне. На русском и узбекском.',
    fQrTitle: 'QR-пропуск', fQr: 'Код на экране телефона — администратор сканирует его на входе.',
    fFaceTitle: 'Вход по лицу', fFace: 'Загрузите фото в приложении — турникет узнает вас и откроется сам.',
    fMembershipTitle: 'Абонемент в телефоне', fMembership: 'Срок, посещения, заморозка и продление — без звонков на ресепшн.',
    fTrainerTitle: 'Тренер', fTrainer: 'Выберите тренера, отправьте заявку и смотрите расписание тренировок.',
    fFoodTitle: 'Дневник питания', fFood: 'Сфотографируйте блюдо или штрихкод — калории и БЖУ посчитаются сами.',
    fNotifyTitle: 'Уведомления', fNotify: 'Сообщим, когда тренер ответит на заявку, назначит тренировку или изменится абонемент.',
    contactsTitle: 'Контакты', privacy: 'Политика конфиденциальности', deleteAccount: 'Удаление аккаунта',
    loading: 'Загружаем…', plansEmpty: 'Абонементы скоро появятся на сайте. Узнать цены можно на ресепшн.',
    loadError: 'Не удалось загрузить. Обновите страницу чуть позже.',
    unlimited: 'Безлимит', visits: (n: number) => `${n} ${plural(n, 'посещение', 'посещения', 'посещений')}`,
    days: (n: number) => duration(n, 'ru'), sum: 'сум',
    experience: (n: number) => `Опыт ${n} ${plural(n, 'год', 'года', 'лет')}`,
    storesSoon: 'Скоро в App Store и Google Play', appStore: 'Скачать в App Store', googlePlay: 'Скачать в Google Play',
    address: 'Адрес', hours: 'Часы работы', phone: 'Телефон', email: 'Почта', telegram: 'Telegram', instagram: 'Instagram',
    map: 'Открыть на карте',
  },
  uz: {
    navLabel: 'Bo‘limlar', navPlans: 'Abonementlar', navTrainers: 'Murabbiylar', navApp: 'Ilova', navContacts: 'Aloqa',
    heroEyebrow: 'Fitnes-klub', heroTitle: 'Fitness Formula bilan shug‘ullaning',
    heroLead: 'Abonement, klubga kirish va murabbiy — bitta ilovada. Kirishda QR-kodni ko‘rsating yoki turniketdan yuz orqali o‘ting.',
    heroPlans: 'Abonement tanlash', heroApp: 'Klub ilovasi', passTitle: 'QR-ruxsatnoma', passHint: 'Resepshnda ko‘rsating',
    promosTitle: 'Aksiyalar', plansTitle: 'Abonementlar',
    plansLead: 'Resepshnda rasmiylashtiring yoki ilovada so‘rov yuboring — to‘lov paytida administrator uni tasdiqlaydi.',
    trainersTitle: 'Murabbiylar', trainersLead: 'Ilovada murabbiy tanlang va unga so‘rov yuboring.',
    appTitle: 'Klub ilovasi', appLead: 'Mashg‘ulotlar uchun kerakli hamma narsa — telefonda. Rus va o‘zbek tillarida.',
    fQrTitle: 'QR-ruxsatnoma', fQr: 'Telefon ekranidagi kod — administrator uni kirishda skanerlaydi.',
    fFaceTitle: 'Yuz orqali kirish', fFace: 'Ilovaga rasm yuklang — turniket sizni taniydi va o‘zi ochiladi.',
    fMembershipTitle: 'Abonement telefonda', fMembership: 'Muddat, tashriflar, muzlatish va uzaytirish — resepshnga qo‘ng‘iroqsiz.',
    fTrainerTitle: 'Murabbiy', fTrainer: 'Murabbiy tanlang, so‘rov yuboring va mashg‘ulotlar jadvalini kuzating.',
    fFoodTitle: 'Ovqatlanish kundaligi', fFood: 'Taom yoki shtrix-kodni suratga oling — kaloriya va BJU o‘zi hisoblanadi.',
    fNotifyTitle: 'Bildirishnomalar', fNotify: 'Murabbiy so‘rovga javob berganda, mashg‘ulot belgilaganda yoki abonement o‘zgarganda xabar beramiz.',
    contactsTitle: 'Aloqa', privacy: 'Maxfiylik siyosati', deleteAccount: 'Akkauntni o‘chirish',
    loading: 'Yuklanmoqda…', plansEmpty: 'Abonementlar tez orada saytda paydo bo‘ladi. Narxlarni resepshnda bilib olishingiz mumkin.',
    loadError: 'Yuklab bo‘lmadi. Birozdan so‘ng sahifani yangilang.',
    unlimited: 'Cheksiz', visits: (n: number) => `${n} ta tashrif`, days: (n: number) => duration(n, 'uz'), sum: 'so‘m',
    experience: (n: number) => `${n} yillik tajriba`,
    storesSoon: 'Tez orada App Store va Google Play’da', appStore: 'App Store’dan yuklab olish', googlePlay: 'Google Play’dan yuklab olish',
    address: 'Manzil', hours: 'Ish vaqti', phone: 'Telefon', email: 'Pochta', telegram: 'Telegram', instagram: 'Instagram',
    map: 'Xaritada ochish',
  },
}

type Texts = (typeof texts)['ru']
type TextKey = { [K in keyof Texts]: Texts[K] extends string ? K : never }[keyof Texts]

function plural(n: number, one: string, few: string, many: string): string {
  const m10 = n % 10, m100 = n % 100
  if (m10 === 1 && m100 !== 11) return one
  if (m10 >= 2 && m10 <= 4 && (m100 < 12 || m100 > 14)) return few
  return many
}

/** 30 → «1 месяц», 365 → «12 месяцев» (как считают абонементы), 14 → «14 дней». */
function duration(days: number, lang: Lang): string {
  const months = days % 30 === 0 ? days / 30 : days === 365 || days === 366 ? 12 : null
  if (lang === 'uz') return months ? `${months} oy` : `${days} kun`
  return months ? `${months} ${plural(months, 'месяц', 'месяца', 'месяцев')}` : `${days} ${plural(days, 'день', 'дня', 'дней')}`
}

const stored = (() => { try { return localStorage.getItem('ff.lang') } catch { return null } })()
let lang: Lang = stored === 'uz' || stored === 'ru' ? stored : navigator.language.toLowerCase().startsWith('uz') ? 'uz' : 'ru'
const t = () => texts[lang]

const data: { club?: Club | null; plans?: Plan[] | null; trainers?: Trainer[] | null; banners?: Banner[] | null } = {}

async function load<T>(path: string): Promise<T | null> {
  try {
    const res = await fetch(path, { headers: { Accept: 'application/json' } })
    return res.ok ? ((await res.json()) as T) : null
  } catch {
    return null
  }
}

function el<K extends keyof HTMLElementTagNameMap>(tag: K, attrs: Record<string, string> = {}, ...children: (Node | string | null)[]) {
  const node = document.createElement(tag)
  for (const [k, v] of Object.entries(attrs)) node.setAttribute(k, v)
  for (const c of children) if (c !== null) node.append(c)
  return node
}

const slot = (name: string) => document.querySelector<HTMLElement>(`[data-slot="${name}"]`)!
const section = (id: string) => document.getElementById(id)!
const money = (n: number) => new Intl.NumberFormat('ru-RU', { maximumFractionDigits: 0 }).format(n).replace(/ /g, ' ')

function renderStatic() {
  document.documentElement.lang = lang
  document.querySelectorAll<HTMLElement>('[data-i18n]').forEach(node => {
    const value = t()[node.dataset.i18n as TextKey]
    if (typeof value === 'string') node.textContent = value
  })
  document.querySelectorAll<HTMLElement>('[data-i18n-attr]').forEach(node => {
    const [attr, key] = node.dataset.i18nAttr!.split(':')
    node.setAttribute(attr, t()[key as TextKey])
  })
  document.querySelectorAll<HTMLButtonElement>('[data-lang]').forEach(b => b.setAttribute('aria-pressed', String(b.dataset.lang === lang)))
  slot('year').textContent = String(new Date().getFullYear())
}

function renderPlans() {
  const box = slot('plans')
  if (data.plans === undefined) return
  box.replaceChildren()
  if (data.plans === null) { box.append(el('p', { class: 'muted state' }, t().loadError)); return }
  if (data.plans.length === 0) { box.append(el('p', { class: 'muted state' }, t().plansEmpty)); return }
  for (const p of data.plans) {
    box.append(el('article', { class: 'plan' },
      el('div', { class: 'plan-type' }, p.type === 'Unlimited' ? t().unlimited : t().visits(p.visitLimit ?? 0)),
      el('h3', {}, p.name),
      el('div', { class: 'plan-duration' }, t().days(p.durationDays)),
      el('div', { class: 'plan-price' }, money(p.price), el('span', {}, ` ${t().sum}`)),
      p.description ? el('p', { class: 'muted' }, p.description) : null,
    ))
  }
}

function renderTrainers() {
  const list = data.trainers
  section('trainers').hidden = !list || list.length === 0
  document.querySelector<HTMLElement>('[data-section-link="trainers"]')!.hidden = !list || list.length === 0
  if (!list) return
  slot('trainers').replaceChildren(...list.map(tr => {
    const initials = `${tr.firstName[0] ?? ''}${tr.lastName[0] ?? ''}`
    const photo = tr.photoUrl
      ? el('img', { src: tr.photoUrl, alt: `${tr.firstName} ${tr.lastName}`, loading: 'lazy', width: '320', height: '320' })
      : el('div', { class: 'initials', 'aria-hidden': 'true' }, initials)
    return el('article', { class: 'trainer' },
      el('div', { class: 'trainer-photo' }, photo),
      el('h3', {}, `${tr.firstName} ${tr.lastName}`),
      tr.specialization ? el('div', { class: 'accent-text' }, tr.specialization) : null,
      tr.experienceYears ? el('div', { class: 'muted small' }, t().experience(tr.experienceYears)) : null,
      tr.bio ? el('p', { class: 'muted small clamp' }, tr.bio) : null,
    )
  }))
}

function renderPromos() {
  const list = (data.banners ?? []).filter(b => b.coverUrl)
  section('promos').hidden = list.length === 0
  slot('promos').replaceChildren(...list.map(b => el('article', { class: 'promo' },
    el('img', { src: b.coverUrl!, alt: '', loading: 'lazy' }),
    el('div', { class: 'promo-text' }, el('h3', {}, b.title), b.description ? el('p', {}, b.description) : null),
  )))
}

function renderStores() {
  const c = data.club
  const box = slot('stores')
  box.replaceChildren()
  if (c === undefined) return
  const links = [
    c?.appStoreUrl ? el('a', { class: 'btn btn-primary', href: c.appStoreUrl, rel: 'noopener' }, t().appStore) : null,
    c?.googlePlayUrl ? el('a', { class: 'btn btn-primary', href: c.googlePlayUrl, rel: 'noopener' }, t().googlePlay) : null,
  ].filter(Boolean) as HTMLElement[]
  box.append(...(links.length ? links : [el('p', { class: 'muted' }, t().storesSoon)]))
}

function renderContacts() {
  const c = data.club
  const rows: HTMLElement[] = []
  const row = (label: string, value: Node | string) => rows.push(el('div', { class: 'contact' }, el('span', { class: 'muted small' }, label), el('div', {}, value)))
  if (c) {
    if (c.address) row(t().address, c.address)
    const hours = lang === 'uz' ? c.hoursUz ?? c.hoursRu : c.hoursRu ?? c.hoursUz
    if (hours) row(t().hours, hours)
    if (c.phone) row(t().phone, el('a', { href: `tel:${c.phone.replace(/[^+\d]/g, '')}` }, c.phone))
    if (c.telegram) row(t().telegram, el('a', { href: `https://t.me/${c.telegram.replace(/^@/, '')}`, rel: 'noopener' }, `@${c.telegram.replace(/^@/, '')}`))
    if (c.instagram) row(t().instagram, el('a', { href: `https://instagram.com/${c.instagram.replace(/^@/, '')}`, rel: 'noopener' }, `@${c.instagram.replace(/^@/, '')}`))
    if (c.email) row(t().email, el('a', { href: `mailto:${c.email}` }, c.email))
    if (c.mapUrl) rows.push(el('a', { class: 'btn btn-ghost', href: c.mapUrl, rel: 'noopener' }, t().map))
  }
  section('contacts').hidden = rows.length === 0
  document.querySelector<HTMLElement>('[data-section-link="contacts"]')!.hidden = rows.length === 0
  slot('contacts').replaceChildren(...rows)
}

const icons: Record<string, string> = {
  qr: '<path d="M4 4h6v6H4zM14 4h6v6h-6zM4 14h6v6H4z"/><path d="M14 14h2v2h-2zM18 14h2M14 18h2M18 18h2v2"/>',
  face: '<path d="M3 8V6a3 3 0 0 1 3-3h2M16 3h2a3 3 0 0 1 3 3v2M21 16v2a3 3 0 0 1-3 3h-2M8 21H6a3 3 0 0 1-3-3v-2"/><path d="M9 10v1M15 10v1M9.5 16a4 4 0 0 0 5 0"/>',
  card: '<rect x="2.5" y="5" width="19" height="14" rx="2.5"/><path d="M2.5 10h19M6.5 15h4"/>',
  coach: '<path d="M6.5 6.5v11M17.5 6.5v11M3.5 9v6M20.5 9v6M6.5 12h11"/>',
  food: '<path d="M7 3v8a3 3 0 0 0 3 3v7M10 3v6M4 3v6a3 3 0 0 0 3 3M17 21V3c-2 1-3 3.5-3 7s1 4 3 4"/>',
  bell: '<path d="M6 8a6 6 0 0 1 12 0c0 7 3 8 3 8H3s3-1 3-8"/><path d="M10.3 21a2 2 0 0 0 3.4 0"/>',
}

function render() {
  renderStatic()
  renderPromos()
  renderPlans()
  renderTrainers()
  renderStores()
  renderContacts()
}

document.querySelectorAll<HTMLButtonElement>('[data-lang]').forEach(b => b.addEventListener('click', () => {
  lang = b.dataset.lang as Lang
  try { localStorage.setItem('ff.lang', lang) } catch { /* private mode */ }
  render()
}))

document.querySelectorAll<HTMLElement>('[data-icon]').forEach(node => {
  node.innerHTML = `<svg viewBox="0 0 24 24" aria-hidden="true">${icons[node.dataset.icon!] ?? ''}</svg>`
})
render()
void Promise.all([
  load<Club>('/api/public/club').then(v => { data.club = v }),
  load<Plan[]>('/api/public/plans').then(v => { data.plans = v }),
  load<Trainer[]>('/api/public/trainers').then(v => { data.trainers = v }),
  load<Banner[]>('/api/public/banners').then(v => { data.banners = v }),
]).then(render)
