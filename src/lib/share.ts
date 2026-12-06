export async function shareLink(title: string, url: string): Promise<'shared' | 'copied' | 'cancelled'> {
  if (navigator.share) {
    try {
      await navigator.share({ title, url })
      return 'shared'
    } catch (error) {
      if (error instanceof DOMException && error.name === 'AbortError') return 'cancelled'
    }
  }

  try {
    await navigator.clipboard.writeText(url)
    return 'copied'
  } catch {
    window.prompt('Copy the link', url)
    return 'copied'
  }
}

export function organizerSlug(name: string) {
  return name.normalize('NFKD').replace(/[\u0300-\u036f]/g, '').toLowerCase().trim().replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, '') || 'organizer'
}

export function organizerPath(organizer: { id: string; name: string; city?: string | null }, organizers: Array<{ id: string; name: string; city?: string | null }> = []) {
  const slug = organizerSlug(organizer.name)
  const collisions = organizers.filter(item => item.id !== organizer.id && organizerSlug(item.name) === slug)
  if (!collisions.length) return `/organizers/${slug}`
  const citySlug = organizer.city ? organizerSlug(organizer.city) : ''
  const cityCollisions = collisions.some(item => (item.city ? organizerSlug(item.city) : '') === citySlug)
  return `/organizers/${slug}${citySlug ? `-${citySlug}` : ''}${cityCollisions ? `-${organizer.id.replace(/-/g, '').slice(-6).toLowerCase()}` : ''}`
}

export function organizerShareUrl(organizer: { id: string; name: string; city?: string | null }) {
  return new URL(organizerPath(organizer), window.location.origin).toString()
}

export function eventSlug(title: string) {
  const slug = title.normalize('NFKD').replace(/[\u0300-\u036f]/g, '').toLowerCase()
    .replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, '')
  return slug || 'event'
}

export function eventPath(event: { id: string; title: string }, events: Array<{ id: string; title: string }> = [], base = '/events') {
  const slug = eventSlug(event.title)
  const hasCollision = events.some(item => item.id !== event.id && eventSlug(item.title) === slug)
  const suffix = hasCollision ? `-${event.id.replace(/-/g, '').slice(0, 8).toLowerCase()}` : ''
  return `${base.replace(/\/$/, '')}/${slug}${suffix}`
}
