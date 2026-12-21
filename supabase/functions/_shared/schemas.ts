import { z } from './deps.ts';

export const username = z.string().trim().toLowerCase().regex(/^[a-z0-9._-]{4,32}$/);
// Bounded here; the full policy (checkPassword) runs with identity context.
export const password = z.string().min(1).max(200);
export const centerCode = z.string().trim().toLowerCase().regex(/^[a-z0-9]{4,12}$/);
export const studentNumber = z.coerce.number().int().min(1).max(999_999_999);
export const phone = z.string().trim().regex(/^\+?[0-9]{8,15}$/);
export const personName = z.string().trim().min(2).max(120);
export const activationCode = z.string().trim().max(16).optional();
export const captchaToken = z.string().max(4096).optional();
export const staffPermission = z.enum([
  'students.read',
  'students.write',
  'students.reset_password',
  'attendance.record',
  'attendance.edit',
  'catalog.manage',
  'teachers.invite',
  'payments.collect',
  'payments.void',
  'receipts.print',
  'accounting.view',
  'exams.manage',
  'cashbox.manage',
  'guardians.manage',
  'reports.view',
]);
