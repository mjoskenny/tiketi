import { useState } from 'react';

export const dateKey = (date: Date) => `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}-${String(date.getDate()).padStart(2, '0')}`;

export function EventCalendar({ selected, dates, onSelect }: { selected: string; dates: string[]; onSelect: (value: string) => void }) {
  const [month, setMonth] = useState(() => {
    const date = selected ? new Date(`${selected}T12:00:00`) : new Date();
    return new Date(date.getFullYear(), date.getMonth(), 1);
  });
  const days = new Date(month.getFullYear(), month.getMonth() + 1, 0).getDate();
  const offset = (month.getDay() + 6) % 7;
  const today = dateKey(new Date());
  const heading = month.toLocaleDateString('en-US', { month: 'long', year: 'numeric' });
  return <section className="event-calendar" aria-label="Event calendar">
    <div className="flex items-center justify-between gap-3">
      <button className="calendar-arrow" aria-label="Previous month" onClick={() => setMonth(new Date(month.getFullYear(), month.getMonth() - 1, 1))}>←</button>
      <h2 className="text-base font-bold" aria-live="polite">{heading}</h2>
      <button className="calendar-arrow" aria-label="Next month" onClick={() => setMonth(new Date(month.getFullYear(), month.getMonth() + 1, 1))}>→</button>
    </div>
    <div className="calendar-days mt-4" aria-label={`Choose a date in ${heading}`}>
      {['Mo', 'Tu', 'We', 'Th', 'Fr', 'Sa', 'Su'].map(day => <span className="calendar-weekday" key={day} aria-hidden="true">{day}</span>)}
      {Array.from({ length: offset }, (_, i) => <span key={`blank-${i}`} />)}
      {Array.from({ length: days }, (_, i) => {
        const date = new Date(month.getFullYear(), month.getMonth(), i + 1);
        const key = dateKey(date);
        const count = dates.filter(item => item === key).length;
        return <button className={`calendar-day ${selected === key ? 'selected' : ''}`} key={key} aria-pressed={selected === key} aria-current={today === key ? 'date' : undefined} aria-label={`${date.toLocaleDateString('en-US', { weekday: 'long', month: 'long', day: 'numeric', year: 'numeric' })}, ${count} events`} onClick={() => onSelect(selected === key ? '' : key)}><span>{i + 1}</span>{count > 0 && <i aria-hidden="true" />}</button>;
      })}
    </div>
    <div className="mt-4 flex flex-wrap items-center justify-between gap-2 border-t border-white/10 pt-3"><p className="text-sm text-[#bdbdbd]">A dot marks an event date.</p><button className="min-h-11 text-sm underline underline-offset-4" disabled={!selected} onClick={() => onSelect('')}>Clear selected date</button></div>
  </section>;
}
