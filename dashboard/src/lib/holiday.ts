// Shapes returned by the primesecure.staff_holiday_* functions (migration 20261222180000_holiday_profile).

export type HolidayProfile = {
  enabled: boolean;
  relax_usb: boolean;
  relax_bluetooth: boolean;
  relax_apps: boolean;
  relax_settings: boolean;
  relax_installs: boolean;
  relax_web: boolean;
};

export type HolidayPeriod = {
  id: string;
  school_id: string | null;
  name: string;
  starts_on: string;
  ends_on: string;
  confirmed: boolean;
  source: string;
};

export type HolidaySchool = { id: string; name: string; mode: "off" | "auto" | "on"; active: boolean; devices: number };

export type HolidayNotice = { school_id: string; period_id: string; kind: "holiday_soon" | "school_soon"; sent_at: string; devices: number };

export type HolidayOverview = {
  today: string;
  profile: HolidayProfile;
  periods: HolidayPeriod[];
  schools: HolidaySchool[];
  testing: number;
  notices: HolidayNotice[];
};

export type DeviceHoliday = {
  active: boolean;
  why: "switched_off" | "device_off" | "device_on" | "school_on" | "calendar" | "term_time" | "school_off" | "no_school";
  period?: string;
  ends_on?: string;
  until?: string;
  school_mode: "off" | "auto" | "on";
  override: { state: "on" | "off"; set_at: string; until: string | null } | null;
};

export const MODE_LABEL: Record<HolidaySchool["mode"], string> = {
  off: "Off: always the school's policy",
  auto: "Automatic: follow the term calendar",
  on: "Holiday now (until switched back)",
};
