import { documentValidity, localToday, typeFitsOwner } from './validity';

describe('document validity', () => {
  const today = new Date('2027-01-01T00:00:00Z');
  const at = (d: string) => documentValidity(new Date(`${d}T00:00:00Z`), today, 30);

  it('is valid through the expiry date and expired the day after', () => {
    expect(at('2027-01-01')).toEqual({ status: 'EXPIRING', daysLeft: 0 });
    expect(at('2026-12-31')).toEqual({ status: 'EXPIRED', daysLeft: -1 });
  });

  it('warns from the warning period onwards', () => {
    expect(at('2027-01-31').status).toBe('EXPIRING');
    expect(at('2027-02-01').status).toBe('VALID');
  });

  it('uses the local calendar day, not UTC', () => {
    expect(localToday(new Date('2026-12-31T21:00:00Z'), 'Asia/Dubai').toISOString()).toBe('2027-01-01T00:00:00.000Z');
  });

  it('matches document types to their owner', () => {
    expect(typeFitsOwner('PASSPORT', 'staff')).toBe(true);
    expect(typeFitsOwner('PASSPORT', 'vehicle')).toBe(false);
    expect(typeFitsOwner('VEHICLE_INSURANCE', 'staff')).toBe(false);
    expect(typeFitsOwner('OTHER', 'vehicle')).toBe(true);
  });
});
