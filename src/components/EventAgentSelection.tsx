import { useEffect, useState } from 'react'
import { supabase } from '../lib/supabase'
import type { TicketTier } from '../lib/types'

type PublicEventAgent = {
  assignment_id: string
  agent_name: string
  agent_username: string | null
  agent_avatar_url: string | null
  organizer_name: string
  organizer_phone: string | null
  organizer_website: string | null
}

type Props = {
  eventId: string
  eventTitle: string
  tier: TicketTier
  quantity: number
  isSignedIn: boolean
  navigate: (page: string) => void
}

function safeWebsite(value: string | null) {
  if (!value) return null
  try {
    const url = new URL(/^https?:\/\//i.test(value) ? value : `https://${value}`)
    return url.protocol === 'https:' || url.protocol === 'http:' ? url.toString() : null
  } catch {
    return null
  }
}

function safePhone(value: string | null) {
  const phone = value?.trim().replace(/[^\d+]/g, '') ?? ''
  return /^\+?\d{7,15}$/.test(phone) ? phone : null
}

export default function EventAgentSelection({ eventId, eventTitle, tier, quantity, isSignedIn, navigate }: Props) {
  const [agents, setAgents] = useState<PublicEventAgent[]>([])
  const [selectedAgentId, setSelectedAgentId] = useState('')
  const [loading, setLoading] = useState(true)
  const [loadError, setLoadError] = useState(false)
  const [retryToken, setRetryToken] = useState(0)

  useEffect(() => {
    let active = true
    setLoading(true)
    setLoadError(false)
    setSelectedAgentId('')

    void (async () => {
      try {
        const { data, error } = await supabase.rpc('get_public_event_ticket_agents', {
          p_event_id: eventId,
          p_ticket_tier_id: tier.id,
          p_quantity: quantity,
        })
        if (!active) return
        if (error) {
          setAgents([])
          setLoadError(true)
        } else {
          setAgents((data ?? []) as PublicEventAgent[])
        }
        setLoading(false)
      } catch {
        if (!active) return
        setAgents([])
        setLoadError(true)
        setLoading(false)
      }
    })()

    return () => { active = false }
  }, [eventId, tier.id, quantity, retryToken])

  const selectedAgent = agents.find(agent => agent.assignment_id === selectedAgentId) ?? null
  const phone = safePhone(selectedAgent?.organizer_phone ?? null)
  const website = safeWebsite(selectedAgent?.organizer_website ?? null)
  const phoneDigits = phone?.replace(/\D/g, '')
  const contactMessage = selectedAgent
    ? `Hello, I am interested in ${quantity} ${tier.name} ticket(s) for ${eventTitle}. Please connect me with ${selectedAgent.agent_name}, the assigned event agent, and share their payment instructions.`
    : ''
  const whatsappUrl = phoneDigits
    ? `https://wa.me/${phoneDigits}?text=${encodeURIComponent(contactMessage)}`
    : null

  return (
    <section className="mt-5 rounded-2xl border p-4 sm:p-5" aria-labelledby="event-agent-selection-title" style={{ background: 'var(--card)', borderColor: 'var(--border)' }}>
      <div>
        <p className="text-[10px] font-bold uppercase tracking-[0.18em]" style={{ color: 'var(--primary)' }}>Agent-assisted ticket sales</p>
        <h3 id="event-agent-selection-title" className="mt-1 text-lg font-bold">Choose an authorized agent</h3>
        <p className="mt-1 text-xs leading-5" style={{ color: 'var(--muted-foreground)' }}>
          {quantity} × {tier.name} · {tier.price.toLocaleString()} BIF each. Agent availability is checked for this event, ticket category, and quantity.
        </p>
      </div>

      {loading ? (
        <p className="mt-4 rounded-xl px-3 py-4 text-sm" role="status" style={{ background: 'var(--muted)', color: 'var(--muted-foreground)' }}>Checking authorized agents…</p>
      ) : loadError ? (
        <div className="mt-4 rounded-xl border border-amber-400/20 px-3 py-4 text-sm" role="alert" style={{ background: 'rgba(245,158,11,.08)', color: 'var(--foreground)' }}>
          Agent availability could not be verified right now. Please try again later. Direct checkout and iHela payment are not available.
          <button type="button" className="ml-2 font-bold underline" onClick={() => setRetryToken(value => value + 1)}>Try again</button>
        </div>
      ) : agents.length === 0 ? (
        <p className="mt-4 rounded-xl px-3 py-4 text-sm" role="status" style={{ background: 'var(--muted)', color: 'var(--muted-foreground)' }}>
          Tickets in this category and quantity are currently unavailable through authorized agents. Please check back later; there is no direct-payment fallback.
        </p>
      ) : (
        <>
          <div className="mt-4 grid gap-2 sm:grid-cols-2">
            {agents.map(agent => {
              const selected = agent.assignment_id === selectedAgentId
              return (
                <button
                  key={agent.assignment_id}
                  type="button"
                  onClick={() => setSelectedAgentId(agent.assignment_id)}
                  aria-pressed={selected}
                  className="flex min-w-0 items-center gap-3 rounded-xl border p-3 text-left transition-colors"
                  style={{ background: selected ? 'color-mix(in srgb, var(--primary) 10%, var(--card))' : 'var(--muted)', borderColor: selected ? 'var(--primary)' : 'var(--border)' }}
                >
                  {agent.agent_avatar_url
                    ? <img src={agent.agent_avatar_url} alt="" className="h-10 w-10 shrink-0 rounded-full object-cover" />
                    : <span aria-hidden="true" className="flex h-10 w-10 shrink-0 items-center justify-center rounded-full text-sm font-bold" style={{ background: 'var(--card)', color: 'var(--primary)' }}>{agent.agent_name.slice(0, 1).toUpperCase()}</span>}
                  <span className="min-w-0 flex-1">
                    <strong className="block truncate text-sm">{agent.agent_name}</strong>
                    {agent.agent_username && <small className="block truncate" style={{ color: 'var(--muted-foreground)' }}>@{agent.agent_username.replace(/^@/, '')}</small>}
                  </span>
                  <span aria-hidden="true" className="flex h-4 w-4 shrink-0 items-center justify-center rounded-full border" style={{ borderColor: selected ? 'var(--primary)' : 'var(--border)', background: selected ? 'var(--primary)' : 'transparent' }}>
                    {selected && <span className="h-1.5 w-1.5 rounded-full" style={{ background: 'var(--primary-foreground)' }} />}
                  </span>
                </button>
              )
            })}
          </div>

          {selectedAgent && (
            <div className="mt-4 rounded-xl border p-4" style={{ borderColor: 'var(--border)', background: 'rgba(255,255,255,.025)' }}>
              <p className="text-sm font-bold">Next: arrange payment with {selectedAgent.agent_name}</p>
              <ol className="mt-2 list-inside list-decimal space-y-1 text-xs leading-5" style={{ color: 'var(--muted-foreground)' }}>
                <li>Contact the event organizer using a public channel below and name your selected agent, ticket category, and quantity.</li>
                <li>The agent will confirm availability, the final amount, and their payment instructions with you.</li>
                <li>Pay the agent directly. Do not send payment to QPassa or use iHela checkout for this journey.</li>
                <li>The agent records the sale only after confirming receipt. Tickets appear in My Tickets only after the backend issues them.</li>
              </ol>

              {(whatsappUrl || phone || website) ? (
                <div className="mt-4 flex flex-wrap gap-2">
                  {whatsappUrl && <a href={whatsappUrl} target="_blank" rel="noreferrer" className="rounded-lg px-3 py-2 text-xs font-bold" style={{ background: 'var(--primary)', color: '#000' }}>Message organizer on WhatsApp</a>}
                  {phone && <a href={`tel:${phone}`} className="rounded-lg px-3 py-2 text-xs font-bold" style={{ background: 'var(--muted)', color: 'var(--foreground)' }}>Call organizer</a>}
                  {website && <a href={website} target="_blank" rel="noreferrer" className="rounded-lg px-3 py-2 text-xs font-bold" style={{ background: 'var(--muted)', color: 'var(--foreground)' }}>Visit organizer website</a>}
                </div>
              ) : (
                <p className="mt-3 text-xs" role="status" style={{ color: 'var(--muted-foreground)' }}>
                  No public organizer contact channel is listed, so we cannot connect you to this agent yet. The agent’s private contact details are not shown; tickets are unavailable through agents until a public contact method is provided.
                </p>
              )}

              <p className="mt-3 border-t pt-3 text-xs" style={{ borderColor: 'var(--border)', color: 'var(--muted-foreground)' }}>
                This page has not created an order and cannot verify payment. {isSignedIn ? 'Check My Tickets for tickets after the agent confirms and records your sale.' : 'After sale, sign in with the same verified email to claim and view your tickets.'}
              </p>
              <button type="button" onClick={() => navigate(isSignedIn ? 'my-tickets' : 'auth-customer')} className="mt-3 text-xs font-bold underline" style={{ color: 'var(--primary)' }}>
                {isSignedIn ? 'My Tickets' : 'Sign in to view or claim issued tickets'}
              </button>
            </div>
          )}
        </>
      )}
    </section>
  )
}
