import { ValidityDocumentType } from '@prisma/client';

const DAY = 86_400_000;

export const DOCUMENT_LABEL: Record<ValidityDocumentType, string> = {
  VEHICLE_REGISTRATION: 'Registration (Mulkiya)',
  VEHICLE_INSURANCE: 'Insurance',
  VEHICLE_INSPECTION: 'Inspection certificate',
  VEHICLE_PERMIT: 'Permit / gate pass',
  EMIRATES_ID: 'Emirates ID',
  PASSPORT: 'Passport',
  RESIDENCE_VISA: 'Residence visa',
  LABOUR_CARD: 'Labour card',
  DRIVING_LICENCE: 'Driving licence',
  MEDICAL_INSURANCE: 'Medical insurance',
  SAFETY_CERTIFICATE: 'Safety certificate',
  OTHER: 'Other document',
};

const VEHICLE_ONLY: ValidityDocumentType[] = ['VEHICLE_REGISTRATION', 'VEHICLE_INSURANCE', 'VEHICLE_INSPECTION', 'VEHICLE_PERMIT'];

export function typeFitsOwner(type: ValidityDocumentType, owner: 'vehicle' | 'staff') {
  return type === 'OTHER' || VEHICLE_ONLY.includes(type) === (owner === 'vehicle');
}

/** Today's calendar date where the company works, as UTC midnight (how @db.Date values are read). */
export function localToday(now = new Date(), timeZone = process.env.TZ_NOTIFICATIONS ?? 'Asia/Dubai') {
  return new Date(`${new Intl.DateTimeFormat('en-CA', { timeZone, year: 'numeric', month: '2-digit', day: '2-digit' }).format(now)}T00:00:00.000Z`);
}

export type ValidityStatus = 'VALID' | 'EXPIRING' | 'EXPIRED';

/** A document still counts as valid on its expiry date. */
export function documentValidity(expiryDate: Date, today: Date, warningDays: number): { status: ValidityStatus; daysLeft: number } {
  const daysLeft = Math.round((expiryDate.getTime() - today.getTime()) / DAY);
  return { daysLeft, status: daysLeft < 0 ? 'EXPIRED' : daysLeft <= warningDays ? 'EXPIRING' : 'VALID' };
}
