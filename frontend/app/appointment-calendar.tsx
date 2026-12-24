"use client";

import { ChevronLeft, ChevronRight } from "lucide-react";
import { useId, type ReactNode } from "react";
import { dateKey, dateLabel } from "../lib/demo-appointments";

const weekdays = ["Lun", "Mar", "Mié", "Jue", "Vie", "Sáb", "Dom"];
const monthLabel = new Intl.DateTimeFormat("es-AR", { month: "long" });
const dayLabel = new Intl.DateTimeFormat("es-AR", { dateStyle: "full" });
const weekdayLabel = new Intl.DateTimeFormat("es-AR", { weekday: "long" });

export function AppointmentCalendar({ now, selectedDate, onSelectDate, dates, entryLabel }: {
  now: number;
  selectedDate: Date;
  onSelectDate: (date: Date) => void;
  dates: number[];
  entryLabel: { singular: string; plural: string };
}) {
  const monthHeading = useId();
  const year = selectedDate.getFullYear();
  const month = selectedDate.getMonth();
  const leadingDays = (new Date(year, month, 1).getDay() + 6) % 7;
  const monthDays = new Date(year, month + 1, 0).getDate();
  const todayKey = dateKey(now);
  const selectedKey = dateKey(selectedDate);
  const dayCounts = new Map<string, number>();
  for (const startsAt of dates) {
    const day = dateKey(startsAt);
    dayCounts.set(day, (dayCounts.get(day) ?? 0) + 1);
  }

  function moveMonth(amount: number) {
    const nextMonth = month + amount;
    const lastDay = new Date(year, nextMonth + 1, 0).getDate();
    onSelectDate(new Date(year, nextMonth, Math.min(selectedDate.getDate(), lastDay)));
  }

  return (
      <section className="calendar-panel" aria-labelledby={monthHeading}>
        <div className="calendar-header">
          <button type="button" className="secondary calendar-arrow" aria-label="Mes anterior" onClick={() => moveMonth(-1)}>
            <ChevronLeft size={20} aria-hidden="true" />
          </button>
          <h2 id={monthHeading} className="calendar-month" aria-live="polite">
            <span className="calendar-month-name">{monthLabel.format(selectedDate)}</span>{" "}
            <span className="calendar-year">{year}</span>
          </h2>
          <button type="button" className="secondary calendar-arrow" aria-label="Mes siguiente" onClick={() => moveMonth(1)}>
            <ChevronRight size={20} aria-hidden="true" />
          </button>
        </div>
        <div className="calendar-grid">
          {weekdays.map(day => <span key={day} className="calendar-weekday" aria-hidden="true">{day}</span>)}
          {Array.from({ length: leadingDays }, (_, index) => <span key={`blank-${index}`} aria-hidden="true" />)}
          {Array.from({ length: monthDays }, (_, index) => {
            const day = index + 1;
            const date = new Date(year, month, day);
            const key = dateKey(date);
            const count = dayCounts.get(key) ?? 0;
            const summary = count > 0 ? `, ${count} ${count === 1 ? entryLabel.singular : entryLabel.plural}` : "";
            return (
              <button
                type="button"
                key={key}
                className="calendar-day"
                aria-label={dayLabel.format(date) + summary}
                aria-current={key === todayKey ? "date" : undefined}
                aria-pressed={key === selectedKey}
                onClick={() => onSelectDate(date)}
              >
                {day}
                {count > 0 && <span className="calendar-dot" aria-hidden="true" />}
              </button>
            );
          })}
        </div>
        <div className="calendar-legend" aria-hidden="true">
          <span><i className="calendar-today-key" /> Hoy</span>
          {dates.length > 0 && <span><i className="calendar-dot" /> Con {entryLabel.plural}</span>}
        </div>
      </section>
  );
}

export function AppointmentDay({ selectedDate, children }: { selectedDate: Date; children: ReactNode }) {
  const dayHeading = useId();
  return (
      <section className="appointment-panel" aria-labelledby={dayHeading}>
        <h2 id={dayHeading} className="appointment-date" aria-live="polite">
          <span>{weekdayLabel.format(selectedDate)}</span>
          <time dateTime={dateKey(selectedDate)}>{dateLabel.format(selectedDate)}</time>
        </h2>
        {children}
      </section>
  );
}
