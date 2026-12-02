import { expect, test, type Page } from '@playwright/test'

// Sign-in, session expiry and sign-out of the admin panel against a REAL running backend. The API is reached through
// the dev server's proxy (relative URLs), so the spec follows whatever baseURL the panel runs on.
// Expired access tokens are simulated by answering 401 once; nothing in the database changes except the spec's own
// sessions. Requires ADMIN_PHONE / ADMIN_PASSWORD of an administrator who has already replaced the temporary password.
const adminPhone = process.env.ADMIN_PHONE
const adminPassword = process.env.ADMIN_PASSWORD

test.skip(!adminPhone || !adminPassword, 'Set ADMIN_PHONE and ADMIN_PASSWORD')

const unauthorized = { status: 401, contentType: 'application/problem+json', body: '{"title":"Unauthorized","status":401,"code":"unauthorized"}' }

async function fillLogin(page: Page) {
  await page.getByLabel('Номер телефона').fill(adminPhone!)
  await page.getByLabel('Пароль').fill(adminPassword!)
  await page.getByRole('button', { name: 'Войти' }).click()
}

async function signIn(page: Page) {
  await page.goto('/login')
  await fillLogin(page)
  await expect(page.getByRole('heading', { name: 'Обзор' })).toBeVisible()
}

const refreshToken = (page: Page) => page.evaluate(() => sessionStorage.getItem('ff.admin.refresh'))

test('a deep link opened while signed out leads back to that page after signing in', async ({ page }) => {
  await page.goto('/trainers?x=1')
  await expect(page).toHaveURL(/\/login$/)
  await fillLogin(page)
  await expect(page).toHaveURL(/\/trainers\?x=1$/)
  await expect(page.getByRole('heading', { name: 'Тренеры' })).toBeVisible()
})

test('change password after the access token expired refreshes the session instead of showing "Unauthorized"', async ({ page }) => {
  await signIn(page)
  await page.getByRole('link', { name: 'Сменить пароль' }).click()
  let first = true
  await page.route('**/api/auth/change-password', route => {
    if (first) { first = false; return route.fulfill(unauthorized) }
    return route.continue()
  })
  // A wrong current password: the real server answers after the retry, and nothing is changed.
  await page.getByLabel('Текущий пароль').fill(`not-${adminPassword}`)
  await page.getByLabel(/^Новый пароль/).fill('E2eNotUsed123')
  await page.getByLabel('Повторите новый пароль').fill('E2eNotUsed123')
  await page.getByRole('button', { name: 'Сохранить пароль' }).click()
  await expect(page.getByRole('alert')).toHaveText('Текущий пароль указан неверно.')
  await expect(page).toHaveURL(/\/password$/)
})

test('server validation messages under the fields are in Russian', async ({ page }) => {
  await signIn(page)
  await page.getByRole('link', { name: 'Сменить пароль' }).click()
  // Long enough for the browser, rejected by the server (no digits); validation runs before the password check.
  await page.getByLabel('Текущий пароль').fill('anything')
  await page.getByLabel(/^Новый пароль/).fill('onlyletters')
  await page.getByLabel('Повторите новый пароль').fill('onlyletters')
  await page.getByRole('button', { name: 'Сохранить пароль' }).click()
  await expect(page.locator('.field-error')).toHaveText('Не менее 8 символов, буквы и цифры.')
  await expect(page.getByText(/Password must be/)).toHaveCount(0)
})

test('sign-out ends the session on the server even with an expired access token', async ({ page }) => {
  await signIn(page)
  const token = await refreshToken(page)
  expect(token).toBeTruthy()
  await page.route('**/api/auth/logout', route =>
    route.continue({ headers: { ...route.request().headers(), authorization: 'Bearer expired.access.token' } }))
  const logout = page.waitForResponse(r => r.url().endsWith('/api/auth/logout'))
  await page.getByRole('button', { name: 'Выйти' }).click()
  expect((await logout).status()).toBe(204)
  await expect(page).toHaveURL(/\/login/)
  const reuse = await page.request.post('/api/auth/refresh', { data: { refreshToken: token } })
  expect(reuse.status()).toBe(401)
})

test('a session ended on the server goes to the login page once and comes back to the page after signing in', async ({ page }) => {
  await signIn(page)
  const refreshes: string[] = []
  page.on('request', r => { if (r.url().endsWith('/api/auth/refresh')) refreshes.push(r.url()) })
  // The refresh token was revoked (e.g. the password was reset): the server rejects it.
  await page.evaluate(() => sessionStorage.setItem('ff.admin.refresh', 'revoked'))
  await page.route('**/api/admin/trainers**', route => route.fulfill(unauthorized))
  await page.getByRole('link', { name: 'Тренеры' }).click()
  await expect(page).toHaveURL(/\/login$/)
  await page.waitForTimeout(500)
  expect(refreshes).toHaveLength(1) // no refresh loop
  await page.unroute('**/api/admin/trainers**')
  await fillLogin(page)
  await expect(page).toHaveURL(/\/trainers$/)
})

test('a busy server during the token refresh does not sign the administrator out', async ({ page }) => {
  await signIn(page)
  await page.route('**/api/auth/refresh', route =>
    route.fulfill({ status: 429, contentType: 'application/problem+json', body: '{"status":429,"code":"too_many_requests"}' }))
  await page.route('**/api/admin/trainers**', route => route.fulfill(unauthorized))
  await page.getByRole('link', { name: 'Тренеры' }).click()
  await expect(page.getByRole('alert')).toContainText('Сервер недоступен')
  await expect(page).toHaveURL(/\/trainers$/)
  expect(await refreshToken(page)).toBeTruthy()

  // Once the server answers again, the same session continues.
  await page.unroute('**/api/auth/refresh')
  await page.unroute('**/api/admin/trainers**')
  await page.getByRole('button', { name: 'Повторить' }).click()
  await expect(page.getByRole('alert')).toHaveCount(0)
  await expect(page.getByRole('heading', { name: 'Тренеры' })).toBeVisible()
})

test('a client account cannot use the panel', async ({ page, request }) => {
  const phone = `+99890${Date.now().toString().slice(-7)}`
  const reg = await request.post('/api/auth/register', { data: { phone, password: 'E2eClient123', firstName: 'E2E', lastName: 'Client' } })
  expect(reg.status()).toBe(200)
  const session = (await reg.json()).refreshToken as string
  await page.goto('/login')
  await page.getByLabel('Номер телефона').fill(phone)
  await page.getByLabel('Пароль').fill('E2eClient123')
  const logout = page.waitForResponse(r => r.url().endsWith('/api/auth/logout'))
  await page.getByRole('button', { name: 'Войти' }).click()
  await expect(page.getByRole('alert')).toHaveText('Доступ только для администраторов.')
  expect((await logout).status()).toBe(204)
  expect(await refreshToken(page)).toBeNull()
  // The registration session is untouched; only the panel's own sign-in was ended.
  expect((await request.post('/api/auth/refresh', { data: { refreshToken: session } })).status()).toBe(200)
})
