import { Hono, type Context } from "npm:hono";
import { cors } from "npm:hono/cors";
import { logger } from "npm:hono/logger";
import * as kv from "./kv_store.tsx";
import { createPaymentAdapter } from "./payments.ts";
import { createClient } from "jsr:@supabase/supabase-js@2.49.8";
import { jsPDF } from "npm:jspdf@4.2.1";
const app = new Hono();
const MVP_FREE_ONLY = true;

const admin = () => createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!);

async function imageDataUrl(url: string): Promise<string | null> {
  try {
    const response = await fetch(url);
    if (!response.ok) return null;
    const bytes = new Uint8Array(await response.arrayBuffer());
    let binary = '';
    const chunkSize = 0x8000;
    for (let offset = 0; offset < bytes.length; offset += chunkSize) {
      binary += String.fromCharCode(...bytes.subarray(offset, offset + chunkSize));
    }
    return `data:${response.headers.get('content-type') || 'image/png'};base64,${btoa(binary)}`;
  } catch {
    return null;
  }
}

async function pdfAttachment(ticket: {
  id?: string;
  qr_code: string;
  holder_name?: string | null;
  holder_email?: string | null;
  holder_phone?: string | null;
  created_at?: string | null;
}, order: { holder_name?: string | null; holder_email?: string | null; holder_phone?: string | null }, event: {
  title?: string | null;
  date?: string | null;
  time?: string | null;
  end_time?: string | null;
  venue?: string | null;
  cover_image?: string | null;
}, tier: { name?: string | null; price?: number | null; group_size?: number | null; expires_at?: string | null; extra_info?: string | null }) {
  // Match the attendee-facing admission ticket card; intentionally omit ticket status.
  const title = event.title || 'Event';
  const venue = event.venue || 'Venue to be announced';
  const ticketCode = ticket.qr_code;
  const ticketType = tier.name || 'Admission';
  const ticketHolderName = ticket.holder_name || order.holder_name || 'Attendee';
  const ticketReference = ticket.id || ticketCode;
  const shortReference = ticketReference.slice(0, 12).toUpperCase() || '—';
  const parsedDate = event.date ? new Date(`${event.date}T12:00:00`) : null;
  const eventDate = parsedDate && !Number.isNaN(parsedDate.getTime())
    ? new Intl.DateTimeFormat('en-GB', { day: 'numeric', month: 'short' }).format(parsedDate)
    : event.date || 'Date to be announced';
  const eventTime = event.time?.slice(0, 5) || 'Time to be announced';
  const pdf = new jsPDF({ orientation: 'portrait', unit: 'mm', format: [100, 170] });
  const pageWidth = 100;
  const pageHeight = 170;
  const cover = event.cover_image ? await imageDataUrl(event.cover_image) : null;
  const qr = ticketCode
    ? await imageDataUrl(`https://api.qrserver.com/v1/create-qr-code/?data=${encodeURIComponent(ticketCode)}&size=420x420&format=png`)
    : null;

  pdf.setFillColor(241, 240, 235);
  pdf.rect(0, 0, pageWidth, pageHeight, 'F');
  pdf.setFillColor(41, 41, 41);
  pdf.rect(0, 0, pageWidth, 52, 'F');
  if (cover) {
    const coverFormat = cover.startsWith('data:image/png') ? 'PNG' : 'JPEG';
    pdf.addImage(cover, coverFormat, 0, 0, pageWidth, 52);
    pdf.setFillColor(0, 0, 0);
    pdf.setGState(new pdf.GState({ opacity: 0.38 }));
    pdf.rect(0, 0, pageWidth, 52, 'F');
    pdf.setGState(new pdf.GState({ opacity: 1 }));
  }

  // Brand mark and event artwork header.
  pdf.setFillColor(249, 112, 21);
  pdf.circle(11, 12, 3.2, 'F');
  pdf.setTextColor(255, 255, 255);
  pdf.setFont('helvetica', 'bold');
  pdf.setFontSize(7);
  pdf.text('Q', 11, 13.2, { align: 'center' });
  pdf.setFontSize(9);
  pdf.text('QPassa', 16, 13);
  pdf.setFontSize(15);
  const titleLines = pdf.splitTextToSize(title, 82).slice(0, 2);
  pdf.text(titleLines, 8, titleLines.length > 1 ? 37 : 42);
  pdf.setFont('helvetica', 'normal');
  pdf.setFontSize(6.5);
  pdf.text(pdf.splitTextToSize(venue, 82).slice(0, 1), 8, 48);

  // Ticket details section.
  pdf.setFillColor(241, 240, 235);
  pdf.rect(0, 52, pageWidth, 49, 'F');
  pdf.setTextColor(25, 25, 25);
  pdf.setDrawColor(170, 170, 170);
  pdf.setLineWidth(0.25);
  pdf.setFontSize(7);
  const tierWidth = Math.min(72, Math.max(18, pdf.getTextWidth(ticketType) + 8));
  pdf.roundedRect(8, 57, tierWidth, 7, 3.5, 3.5, 'S');
  pdf.setFont('helvetica', 'normal');
  pdf.setFontSize(6.5);
  pdf.text(ticketType, 12, 61.6, { maxWidth: tierWidth - 8 });

  pdf.setFont('helvetica', 'bold');
  pdf.setFontSize(8);
  pdf.text(eventDate, 8, 73);
  pdf.setFont('helvetica', 'normal');
  pdf.setTextColor(85, 85, 85);
  pdf.setFontSize(6.5);
  pdf.text(`${eventTime} · Local event time`, 8, 78);
  pdf.setDrawColor(207, 206, 200);
  pdf.line(8, 83, pageWidth - 8, 83);
  pdf.setTextColor(85, 85, 85);
  pdf.setFontSize(5.5);
  pdf.text('ISSUED TO', 8, 89);
  pdf.text('TICKET REFERENCE', 65, 89);
  pdf.setTextColor(25, 25, 25);
  pdf.setFont('helvetica', 'bold');
  pdf.setFontSize(6.5);
  pdf.text(pdf.splitTextToSize(ticketHolderName, 52).slice(0, 2), 8, 94);
  pdf.text(shortReference, 65, 94, { maxWidth: 27 });

  // Perforated edge and detachable QR-code stub.
  pdf.setFillColor(241, 240, 235);
  pdf.circle(2, 101, 3, 'F');
  pdf.circle(pageWidth - 2, 101, 3, 'F');
  pdf.setDrawColor(170, 169, 169);
  pdf.setLineDashPattern([1, 1], 0);
  pdf.line(9, 101, pageWidth - 9, 101);
  pdf.setLineDashPattern([], 0);

  pdf.setTextColor(25, 25, 25);
  pdf.setFont('helvetica', 'bold');
  pdf.setFontSize(6.5);
  pdf.text('QPASSA TICKET', 8, 109);
  // Small ticket-stub icon.
  pdf.setDrawColor(65, 65, 65);
  pdf.roundedRect(88, 106, 4, 3, 0.6, 0.6, 'S');
  pdf.line(90, 106, 90, 109);
  pdf.setFillColor(241, 240, 235);
  pdf.circle(90, 107.5, 0.55, 'F');
  pdf.setFillColor(255, 255, 255);
  pdf.setDrawColor(220, 216, 207);
  pdf.roundedRect(32, 114, 36, 36, 2.5, 2.5, 'FD');
  if (qr) {
    pdf.addImage(qr, 'PNG', 35, 117, 30, 30);
  }
  pdf.setFont('courier', 'normal');
  pdf.setFontSize(4.5);
  pdf.text(ticketReference, pageWidth / 2, 155, { align: 'center', maxWidth: 86 });
  pdf.setFont('helvetica', 'normal');
  pdf.setTextColor(85, 85, 85);
  pdf.setFontSize(5);
  pdf.text('Present this QR code at the event entrance.', pageWidth / 2, 160, { align: 'center' });
  return pdf.output('arraybuffer');
}

async function sendConfirmationEmail(to: string, title: string, ticketPdf: ArrayBuffer, ticketDetails: {
  event: { date?: string | null; time?: string | null; venue?: string | null; cover_image?: string | null };
  order: { holder_name?: string | null; holder_email?: string | null };
  ticket: { id?: string | null; qr_code: string; status?: string | null; holder_name?: string | null; holder_email?: string | null };
  tier: { name?: string | null };
}): Promise<{ sent: boolean; reason?: string }> {
  if (!to || !to.includes('@')) return { sent: false, reason: 'Ticket holder has no valid email address' };
  const apiKey = Deno.env.get('RESEND_API_KEY');
  const from = Deno.env.get('EMAIL_FROM') || 'QPassa <onboarding@resend.dev>';
  if (!apiKey) return { sent: false, reason: 'Email delivery is not configured: RESEND_API_KEY is missing' };
  const escapeHtml = (value: string) => value.replace(/[&<>"']/g, character => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[character] ?? character);
  const safe = (value?: string | null) => escapeHtml(value?.trim() || '—');
  const { event, order, ticket, tier } = ticketDetails;
  const parsedEventDate = event.date ? new Date(`${event.date}T12:00:00`) : null;
  const eventDate = parsedEventDate && !Number.isNaN(parsedEventDate.getTime())
    ? new Intl.DateTimeFormat('en-GB', { weekday: 'long', day: 'numeric', month: 'long', year: 'numeric' }).format(parsedEventDate)
    : event.date || 'Date to be announced';
  const eventTime = event.time?.slice(0, 5) || 'Time to be announced';
  const ticketStatus = ticket.status?.toUpperCase() || 'VALID';
  const ticketReference = ticket.id || '';
  const shortReference = ticketReference.slice(0, 12).toUpperCase() || '—';
  const ticketHolder = ticket.holder_name || order.holder_name || 'Attendee';
  const qrImage = `https://api.qrserver.com/v1/create-qr-code/?data=${encodeURIComponent(ticket.qr_code)}&size=240x240&format=png`;
  const coverBackground = event.cover_image
    ? `background="${escapeHtml(event.cover_image)}" style="height:290px;background-color:#292929;background-image:linear-gradient(#0009,#0001 35%,#000e),url('${escapeHtml(event.cover_image)}');background-position:center;background-size:cover;color:#fff"`
    : 'style="height:290px;background-color:#292929;color:#fff"';
  const emailHtml = `<div style="margin:0;padding:32px 12px;background:#101010;color:#191919;font-family:Arial,Helvetica,sans-serif">
    <table role="presentation" cellpadding="0" cellspacing="0" width="100%" style="max-width:600px;margin:0 auto;overflow:hidden;border-radius:24px;background:#f1f0eb">
      <tr><td valign="top" height="290" ${coverBackground}><table role="presentation" cellpadding="0" cellspacing="0" width="100%" height="290" style="height:290px;color:#fff"><tr><td valign="top" style="padding:24px"><span style="font-size:15px;font-weight:800;letter-spacing:2px">QPASSA</span><span style="float:right;padding:7px 10px;border:1px solid #ffffff60;border-radius:999px;background:#111b;color:#fff;font-size:11px;font-weight:700;letter-spacing:1px">${safe(ticketStatus)}</span></td></tr><tr><td height="130" style="height:130px;font-size:1px;line-height:1px">&nbsp;</td></tr><tr><td valign="bottom" style="padding:16px 24px 24px"><h1 style="margin:0;color:#fff;font-size:28px;line-height:1.12">${safe(title)}</h1><p style="margin:10px 0 0;color:#eeeeee;font-size:14px">${safe(event.venue || 'Venue to be announced')}</p></td></tr></table></td></tr>
      <tr><td style="padding:22px 24px 12px"><table role="presentation" cellpadding="0" cellspacing="0" width="100%"><tr><td style="padding:0 0 18px"><span style="display:inline-block;padding:8px 12px;border:1px solid #aaa;border-radius:999px;font-size:13px">${safe(tier.name || 'Admission')}</span></td><td align="right" style="padding-bottom:18px;color:#333;font-size:11px;font-weight:700;letter-spacing:1px">${safe(ticketStatus)}</td></tr><tr><td colspan="2" style="padding:0 0 18px"><strong style="display:block;font-size:16px">${safe(eventDate)}</strong><span style="display:block;margin-top:5px;color:#555;font-size:14px">${safe(eventTime)} · Local event time</span></td></tr><tr><td colspan="2" style="padding:16px 0 0;border-top:1px solid #cfcec8"><table role="presentation" cellpadding="0" cellspacing="0" width="100%"><tr><td valign="top"><span style="color:#555;font-size:11px;font-weight:700;letter-spacing:1px">ISSUED TO</span><strong style="display:block;margin-top:7px;font-size:15px">${safe(ticketHolder)}</strong></td><td valign="top" align="right"><span style="color:#555;font-size:11px;font-weight:700;letter-spacing:1px">TICKET REFERENCE</span><strong style="display:block;margin-top:7px;font-size:14px">${safe(shortReference)}</strong></td></tr></table></td></tr></table></td></tr>
      <tr><td style="padding:0 24px"><div style="border-top:2px dashed #aaa"></div></td></tr>
      <tr><td align="center" style="padding:18px 24px 24px"><div style="font-size:13px;font-weight:800;letter-spacing:1px">QPASSA TICKET</div><img src="${escapeHtml(qrImage)}" width="180" height="180" alt="Ticket QR code" style="display:block;width:180px;height:180px;margin:16px auto 0;border:0" /><div style="margin-top:8px;color:#333;font-family:monospace;font-size:12px;letter-spacing:1px;overflow-wrap:anywhere">${safe(ticketReference)}</div><p style="margin:10px 0 0;color:#555;font-size:12px;line-height:1.5">Ticket status is verified by QPassa. A printable copy is attached to this email.</p></td></tr>
    </table>
    <p style="max-width:600px;margin:16px auto 0;color:#bdbdbd;font-size:13px;line-height:1.5">Hello ${safe(ticketHolder)}, your ticket for <strong style="color:#fff">${safe(title)}</strong> is confirmed. Present the QR code at the event entrance.</p>
  </div>`;
  try {
    const ticketPdfBytes = new Uint8Array(ticketPdf);
    let ticketPdfBinary = '';
    const chunkSize = 0x8000;
    for (let offset = 0; offset < ticketPdfBytes.length; offset += chunkSize) {
      ticketPdfBinary += String.fromCharCode(...ticketPdfBytes.subarray(offset, offset + chunkSize));
    }
    const response = await fetch('https://api.resend.com/emails', {
      method: 'POST', headers: { Authorization: `Bearer ${apiKey}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({ from, to: [to], subject: `Your QPassa ticket for ${title}`, html: emailHtml, attachments: [{ filename: 'qpassa-ticket.pdf', content: btoa(ticketPdfBinary) }] }),
    });
    if (!response.ok) {
      const providerError = await response.json().catch(() => null) as { message?: string; error?: string } | null;
      return { sent: false, reason: providerError?.message || providerError?.error || `Email provider returned HTTP ${response.status}` };
    }
    return { sent: true };
  } catch {
    return { sent: false, reason: 'Unable to connect to the email provider' };
  }
}

async function sendIssuedOrderEmails(db: ReturnType<typeof admin>, orderId: string) {
  const [{ data: order, error: orderError }, { data: tickets, error: ticketsError }] = await Promise.all([
    db.from('orders').select('id, status, holder_name, holder_email, event_id').eq('id', orderId).maybeSingle(),
    db.from('tickets').select('id, qr_code, status, holder_email, holder_name, holder_phone, created_at, ticket_tiers(name, price, group_size, expires_at, extra_info)').eq('order_id', orderId),
  ]);
  if (orderError || !order || order.status !== 'confirmed') return { sentCount: 0, total: 0, failedCount: 1, reason: 'Confirmed ticket order not found' };
  if (ticketsError || !tickets?.length) return { sentCount: 0, total: 0, failedCount: 1, reason: 'No issued tickets were found' };

  const { data: event } = await db.from('events').select('title, date, time, end_time, venue, city, cover_image').eq('id', order.event_id).maybeSingle();
  const results: Array<{ sent: boolean; reason?: string }> = [];
  for (let index = 0; index < tickets.length; index += 5) {
    const batch = tickets.slice(index, index + 5);
    const batchResults = await Promise.all(batch.map(async ticket => {
      const ticketTitle = event?.title ?? 'your event';
      const ticketPdf = await pdfAttachment(ticket, order, event ?? {}, ticket.ticket_tiers ?? {});
      return sendConfirmationEmail(ticket.holder_email || order.holder_email, ticketTitle, ticketPdf, {
        event: event ?? {},
        order,
        ticket,
        tier: ticket.ticket_tiers ?? {},
      });
    }));
    results.push(...batchResults);
  }
  const sentCount = results.filter(result => result.sent).length;
  return {
    sentCount,
    total: tickets.length,
    failedCount: tickets.length - sentCount,
    reason: results.find(result => !result.sent)?.reason,
  };
}

// Enable logger
app.use('*', logger(console.log));

// Enable CORS for all routes and methods
app.use(
  "/*",
  cors({
    origin: "*",
    allowHeaders: ["Content-Type", "Authorization", "apikey"],
    allowMethods: ["GET", "POST", "PUT", "DELETE", "OPTIONS"],
    exposeHeaders: ["Content-Length"],
    maxAge: 600,
  }),
);

// Health check endpoint
app.get("/make-server-4880c4b3/health", (c) => {
  return c.json({ status: "ok" });
});

app.get("/make-server-4880c4b3/payments/health", (c) => {
  if (MVP_FREE_ONLY) return c.json({ configured: false, provider: 'disabled', reason: 'Paid checkout is not available yet' }, 404);
  const env = Deno.env.toObject();
  const requestedProvider = env.MOBILE_MONEY_PAYMENT_PROVIDER?.trim().toLowerCase()
    || (env.PAYMENT_PROVIDER?.trim().toLowerCase() === 'ihela' ? 'unconfigured' : env.PAYMENT_PROVIDER?.trim().toLowerCase())
    || 'unconfigured';
  let ihelaConfigured = false;
  let ihelaError: string | undefined;
  try {
    createPaymentAdapter(env, 'ihela');
    ihelaConfigured = true;
  } catch (error) {
    ihelaError = error instanceof Error ? error.message : 'iHela is not configured';
  }
  try {
    const adapter = createPaymentAdapter(env, requestedProvider);
    const configured = adapter.name !== 'unconfigured';
    return c.json({ configured, provider: adapter.name, ihelaConfigured, ihelaError }, configured ? 200 : 503);
  } catch (error) {
    return c.json({ configured: false, provider: requestedProvider, error: error instanceof Error ? error.message : "Payment provider unavailable", ihelaConfigured, ihelaError }, 503);
  }
});

async function initializePayment(c: Parameters<typeof app.post>[1]) {
  if (MVP_FREE_ONLY) return c.json({ error: 'Paid checkout is not available yet' }, 404);
  try {
    const authorization = c.req.header('Authorization');
    if (!authorization) return c.json({ error: 'Sign in is required to start a payment' }, 401);
    const userClient = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_ANON_KEY')!, {
      global: { headers: { Authorization: authorization } },
    });
    const accessToken = authorization.replace(/^Bearer\s+/i, '');
    const { data: { user }, error: authError } = await userClient.auth.getUser(accessToken);
    if (authError || !user) return c.json({ error: 'Your session is invalid or expired' }, 401);

    const input = await c.req.json() as { orderId?: string; method?: 'card' | 'mobile_money' | 'ihela'; paymentPhone?: string };
    if (!input.orderId || !['card', 'mobile_money', 'ihela'].includes(input.method ?? '')) {
      return c.json({ error: 'orderId and a supported payment method are required' }, 400);
    }

    const db = admin();
    const { data: order, error: orderReadError } = await db.from('orders')
      .select('id, customer_id, status, total, holder_name, holder_email, holder_phone')
      .eq('id', input.orderId)
      .maybeSingle();
    if (orderReadError || !order || order.customer_id !== user.id) return c.json({ error: 'Order not found' }, 404);
    if (order.status !== 'pending') return c.json({ error: 'This order is not awaiting payment' }, 409);

    const { data: settings } = await db.from('platform_settings')
      .select('ticket_sales_enabled, card_payments_enabled, mobile_money_enabled')
      .eq('id', true)
      .maybeSingle();
    if (!settings?.ticket_sales_enabled) return c.json({ error: 'Ticket sales are currently paused' }, 409);
    if (input.method === 'card' && !settings.card_payments_enabled) return c.json({ error: 'Card payments are currently unavailable' }, 409);
    if (input.method === 'mobile_money' && !settings.mobile_money_enabled) return c.json({ error: 'Mobile Money payments are currently unavailable' }, 409);

    const env = Deno.env.toObject();
    const mobileMoneyProvider = env.MOBILE_MONEY_PAYMENT_PROVIDER?.trim().toLowerCase()
      || (env.PAYMENT_PROVIDER?.trim().toLowerCase() === 'ihela' ? 'unconfigured' : undefined);
    const adapter = input.method === 'ihela'
      ? createPaymentAdapter(env, 'ihela')
      : input.method === 'mobile_money' && mobileMoneyProvider
        ? createPaymentAdapter(env, mobileMoneyProvider)
        : createPaymentAdapter(env);
    const paymentMethod = input.method === 'ihela' ? 'mobile_money' : input.method;
    const paymentPhone = paymentMethod === 'mobile_money' ? (input.paymentPhone?.trim() || order.holder_phone || '') : order.holder_phone || '';
    if (paymentMethod === 'mobile_money' && adapter.name !== 'ihela' && !/^\+?[0-9 ()-]{8,20}$/.test(paymentPhone)) {
      return c.json({ error: 'A valid Mobile Money phone number is required' }, 400);
    }

    const appBaseUrl = Deno.env.get('APP_BASE_URL') || c.req.header('Origin');
    if (!appBaseUrl) return c.json({ error: 'APP_BASE_URL is not configured for payment returns' }, 503);
    const appUrl = new URL(appBaseUrl);
    if (appUrl.protocol !== 'https:' && appUrl.hostname !== 'localhost' && appUrl.hostname !== '127.0.0.1') {
      return c.json({ error: 'Payment return URL must use HTTPS' }, 400);
    }
    const returnUrl = new URL('/my-tickets', appUrl);
    returnUrl.searchParams.set('order_id', order.id);
    const webhookUrl = Deno.env.get('PAYMENT_WEBHOOK_URL') || `${Deno.env.get('SUPABASE_URL')}/functions/v1/server/make-server-4880c4b3/payments/webhook`;
    const method = paymentMethod!;
    const session = await adapter.createPayment({
      orderId: order.id,
      amount: Number(order.total),
      currency: 'BIF',
      method,
      customer: { name: order.holder_name || 'QPassa Customer', email: order.holder_email || '', phone: paymentPhone },
      returnUrl: returnUrl.toString(),
      webhookUrl,
    });
    const { error: attemptError } = await db.from('payment_attempts').insert({
      order_id: order.id,
      provider: session.provider,
      provider_reference: session.reference,
      method,
      amount: Number(order.total),
      currency: 'BIF',
      status: 'pending',
      checkout_url: session.checkoutUrl,
    });
    if (attemptError) throw attemptError;
    const { data: updatedOrder, error: orderError } = await db.from('orders')
      .update({ payment_provider: session.provider, payment_reference: session.reference, payment_checkout_url: session.checkoutUrl, payment_expires_at: session.expiresAt, payment_method: method })
      .eq('id', order.id)
      .eq('customer_id', user.id)
      .eq('status', 'pending')
      .select('id')
      .maybeSingle();
    if (orderError) throw orderError;
    if (!updatedOrder) return c.json({ error: 'This order is no longer awaiting payment' }, 409);
    return c.json(session, 201);
  } catch (error) {
    console.error('Payment initialization failed', error);
    return c.json({ error: error instanceof Error ? error.message : "Unable to initialize payment" }, 503);
  }
}

app.post("/make-server-4880c4b3", initializePayment);
app.post("/make-server-4880c4b3/payments/initialize", initializePayment);

app.post("/make-server-4880c4b3/payments/ihela/status", async (c) => {
  if (MVP_FREE_ONLY) return c.json({ error: 'Paid checkout is not available yet' }, 404);
  try {
    const authorization = c.req.header('Authorization');
    if (!authorization) return c.json({ error: 'Sign in is required to check payment status' }, 401);
    const userClient = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_ANON_KEY')!, {
      global: { headers: { Authorization: authorization } },
    });
    const accessToken = authorization.replace(/^Bearer\s+/i, '');
    const { data: { user }, error: authError } = await userClient.auth.getUser(accessToken);
    if (authError || !user) return c.json({ error: 'Your session is invalid or expired' }, 401);

    const { orderId } = await c.req.json() as { orderId?: string };
    if (!orderId) return c.json({ error: 'orderId is required' }, 400);
    const db = admin();
    const { data: order, error: orderError } = await db.from('orders')
      .select('id, customer_id, status, total, payment_provider, payment_method')
      .eq('id', orderId)
      .maybeSingle();
    if (orderError || !order || order.customer_id !== user.id) return c.json({ error: 'Order not found' }, 404);
    if (order.status === 'confirmed') return c.json({ status: 'succeeded' });
    if (order.status !== 'pending' || order.payment_provider !== 'ihela') {
      return c.json({ error: 'This order is not awaiting an iHela payment' }, 409);
    }

    const adapter = createPaymentAdapter(Deno.env.toObject(), 'ihela');
    if (adapter.name !== 'ihela' || !adapter.checkPaymentStatus) {
      return c.json({ error: 'iHela payment status checking is unavailable' }, 503);
    }
    const { data: attempt, error: attemptError } = await db.from('payment_attempts')
      .select('id, provider_reference, amount, currency, status')
      .eq('order_id', order.id)
      .eq('provider', 'ihela')
      .order('created_at', { ascending: false })
      .limit(1)
      .maybeSingle();
    if (attemptError || !attempt?.provider_reference) return c.json({ error: 'No iHela bill was found for this order' }, 404);

    const verified = await adapter.checkPaymentStatus(attempt.provider_reference, order.id);
    if (verified.status === 'succeeded') {
      if (Number(attempt.amount) !== Number(order.total) || attempt.currency.toUpperCase() !== 'BIF') {
        throw new Error('Initialized iHela payment amount or currency does not match the order');
      }
      const { error: confirmationError } = await db.rpc('confirm_paid_ticket_order', {
        p_order_id: order.id,
        p_payment_reference: verified.reference,
        p_provider: 'ihela',
      });
      if (confirmationError) throw confirmationError;
      const { data: claimedAttempt, error: updateError } = await db.from('payment_attempts')
        .update({ status: 'succeeded', provider_reference: verified.reference })
        .eq('id', attempt.id)
        .eq('status', 'pending')
        .select('id')
        .maybeSingle();
      if (updateError) throw updateError;
      if (claimedAttempt) {
        const emailDelivery = await sendIssuedOrderEmails(db, order.id);
        console.log('iHela payment confirmed', { orderId: order.id, ...emailDelivery });
      }
      return c.json({ status: 'succeeded' });
    }

    if (verified.status === 'failed' || verified.status === 'expired') {
      await db.from('payment_attempts').update({ status: verified.status })
        .eq('id', attempt.id)
        .eq('status', 'pending');
    }
    return c.json({ status: verified.status });
  } catch (error) {
    console.error('iHela payment status check failed', error);
    return c.json({ error: error instanceof Error ? error.message : 'Unable to check iHela payment status' }, 503);
  }
});

async function sendOrderTickets(c: Context) {
  try {
    const authorization = c.req.header('Authorization');
    if (!authorization) return c.json({ error: 'Sign in is required' }, 401);
    const userClient = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_ANON_KEY')!, {
      global: { headers: { Authorization: authorization } },
    });
    const accessToken = authorization.replace(/^Bearer\s+/i, '');
    const { data: { user }, error: authError } = await userClient.auth.getUser(accessToken);
    if (authError || !user) return c.json({ error: 'Your session is invalid or expired' }, 401);

    const { orderId } = await c.req.json() as { orderId?: string };
    if (!orderId) return c.json({ error: 'orderId is required' }, 400);

    const { data: canSendOwnTicket, error: emailClaimError } = await userClient.rpc('claim_my_ticket_email', { p_order_id: orderId });
    if (emailClaimError) return c.json({ error: 'Ticket email delivery is unavailable for this order' }, 403);
    if (!canSendOwnTicket) return c.json({ error: 'A ticket email was sent recently. Check your inbox before trying again.' }, 429);

    const db = admin();
    const { data: order, error: orderError } = await db.from('orders')
      .select('id, customer_id, event_id, status, holder_name, holder_email')
      .eq('id', orderId)
      .single();
    if (orderError || !order || order.status !== 'confirmed') return c.json({ error: 'Confirmed sale not found' }, 404);

    if (order.customer_id !== user.id) return c.json({ error: 'You do not have permission to send these tickets' }, 403);

    const delivery = await sendIssuedOrderEmails(db, orderId);
    return c.json(delivery);
  } catch (error) {
    console.error('Ticket email delivery failed', error);
    return c.json({ error: error instanceof Error ? error.message : 'Unable to send ticket email' }, 500);
  }
}

app.post("/make-server-4880c4b3/tickets/send-order", sendOrderTickets);

app.post("/make-server-4880c4b3/payments/demo/complete", async (c) => {
  if (MVP_FREE_ONLY) return c.json({ error: 'Paid checkout is not available yet' }, 404);
  try {
    if ((Deno.env.get('PAYMENT_PROVIDER') || '').trim().toLowerCase() !== 'demo') return c.json({ error: 'Demo payments are not enabled' }, 404);
    const authorization = c.req.header('Authorization');
    if (!authorization) return c.json({ error: 'Sign in is required' }, 401);
    const userClient = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_ANON_KEY')!, {
      global: { headers: { Authorization: authorization } },
    });
    const accessToken = authorization.replace(/^Bearer\s+/i, '');
    const { data: { user }, error: authError } = await userClient.auth.getUser(accessToken);
    if (authError || !user) return c.json({ error: 'Your session is invalid or expired' }, 401);
    const { orderId } = await c.req.json() as { orderId?: string };
    if (!orderId) return c.json({ error: 'orderId is required' }, 400);
    const db = admin();
    const { data: order } = await db.from('orders').select('id, customer_id, status').eq('id', orderId).maybeSingle();
    if (!order || order.customer_id !== user.id || order.status !== 'pending') return c.json({ error: 'Pending order not found' }, 404);
    const { data: tickets, error } = await db.rpc('confirm_paid_ticket_order', { p_order_id: orderId, p_payment_reference: `demo-${orderId}`, p_provider: 'demo' });
    if (error) throw error;
    const delivery = await sendIssuedOrderEmails(db, orderId);
    return c.json({ provider: 'demo', status: 'succeeded', tickets: tickets ?? [], emailSent: delivery.failedCount === 0, emailDelivery: delivery });
  } catch (error) {
    return c.json({ error: error instanceof Error ? error.message : 'Unable to complete demo payment' }, 400);
  }
});

app.post("/make-server-4880c4b3/payments/webhook", async (c) => {
  if (MVP_FREE_ONLY) return c.json({ error: 'Paid checkout is not available yet' }, 404);
  try {
    const adapter = createPaymentAdapter();
    const webhook = await adapter.verifyWebhook(c.req.raw);
    console.log('Verified payment webhook', { provider: webhook.provider, reference: webhook.reference, status: webhook.status });
    if (webhook.orderId && webhook.status !== 'succeeded') {
      const db = admin();
      const attemptStatus = webhook.status === 'cancelled' ? 'cancelled' : webhook.status === 'failed' ? 'failed' : 'pending';
      await db.from('payment_attempts').update({ status: attemptStatus, provider_reference: webhook.reference })
        .eq('order_id', webhook.orderId).eq('provider', webhook.provider);
    }
    if (webhook.status === 'succeeded') {
      if (!webhook.orderId || webhook.amount === undefined || !webhook.currency) throw new Error('Verified payment is missing order, amount, or currency details');
      const db = admin();
      const { data: order, error: orderError } = await db.from('orders')
        .select('id, status, total, payment_provider, payment_method')
        .eq('id', webhook.orderId)
        .maybeSingle();
      if (orderError || !order) throw new Error('Payment order not found');
      if (order.payment_provider !== webhook.provider) throw new Error('Payment provider does not match the order');
      if (Math.abs(Number(order.total) - webhook.amount) >= 0.01 || webhook.currency.toUpperCase() !== 'BIF') {
        throw new Error('Verified payment amount or currency does not match the order');
      }
      const { data: attempts, error: attemptError } = await db.from('payment_attempts')
        .select('provider_reference')
        .eq('order_id', webhook.orderId)
        .eq('provider', webhook.provider);
      if (attemptError || !attempts?.some(attempt => attempt.provider_reference === webhook.reference || webhook.reference === order.id)) {
        throw new Error('Payment reference does not match an initialized attempt');
      }
      const wasPending = order.status === 'pending';
      if (!wasPending && order.status !== 'confirmed') throw new Error('Order is not eligible for payment confirmation');
      const { error } = await db.rpc('confirm_paid_ticket_order', { p_order_id: webhook.orderId, p_payment_reference: webhook.reference, p_provider: webhook.provider });
      if (error) throw error;
      await db.from('orders').update({ payment_method: order.payment_method || 'card' }).eq('id', webhook.orderId);
      await db.from('payment_attempts').update({ status: 'succeeded', provider_reference: webhook.reference })
        .eq('order_id', webhook.orderId).eq('provider', webhook.provider);
      if (wasPending) {
        const emailDelivery = await sendIssuedOrderEmails(db, webhook.orderId);
        console.log('Payment confirmed', { orderId: webhook.orderId, ...emailDelivery });
      }
    }
    return c.body('<?xml version="1.0" encoding="utf-8"?><API3G><Response>OK</Response></API3G>', 200, { 'Content-Type': 'application/xml; charset=utf-8' });
  } catch (error) {
    return c.body('<?xml version="1.0" encoding="utf-8"?><API3G><Response>ERROR</Response></API3G>', 401, { 'Content-Type': 'application/xml; charset=utf-8' });
  }
});

Deno.serve((request) => {
  const url = new URL(request.url);
  const functionPrefix = '/server';
  if (url.pathname === functionPrefix || url.pathname.startsWith(`${functionPrefix}/`)) {
    url.pathname = url.pathname.slice(functionPrefix.length) || '/';
  }
  return app.fetch(new Request(url, request));
});
