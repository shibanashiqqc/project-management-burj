import { Injectable, Logger } from '@nestjs/common';
import { Cron } from '@nestjs/schedule';
import { AttachmentCategory, NotificationType, PaymentStatus, ProjectStatus, Role } from '@prisma/client';
import { PermissionsService } from '../common/permissions';
import { PrismaService } from '../common/prisma.service';
import { SettingsService } from '../settings/settings.module';
import { DOCUMENT_LABEL, documentValidity, localToday } from '../documents/validity';
import { NotificationsService } from './notifications.service';

const DAY = 86_400_000;
export const startOfDay = (d: Date) => new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth(), d.getUTCDate()));
export const isoDay = (d: Date) => startOfDay(d).toISOString().slice(0, 10);
/** ISO week key so overdue reminders repeat weekly instead of daily. */
export const weekKey = (d: Date) => `${d.getUTCFullYear()}-w${Math.floor((startOfDay(d).getTime() / DAY + 3) / 7)}`;

const ACTIVE: ProjectStatus[] = [ProjectStatus.PLANNED, ProjectStatus.ONGOING, ProjectStatus.ON_HOLD];

@Injectable()
export class NotificationSchedulerService {
  private readonly log = new Logger(NotificationSchedulerService.name);
  constructor(
    private prisma: PrismaService,
    private notifications: NotificationsService,
    private settings: SettingsService,
    private permissions: PermissionsService,
  ) {}

  /** Runs every day at 07:00 Gulf time. */
  @Cron('0 7 * * *', { timeZone: process.env.TZ_NOTIFICATIONS ?? 'Asia/Dubai' })
  async scheduled() {
    try {
      const count = await this.runAll(new Date());
      this.log.log(`Daily notification run created ${count} notification(s)`);
    } catch (e) {
      this.log.error('Daily notification run failed', e as Error);
    }
  }

  async runAll(now: Date): Promise<number> {
    const s = await this.settings.get();
    const today = startOfDay(now);
    // Project alerts go to whoever manages projects, money alerts to whoever manages accounts.
    const managers = await this.notifications.usersWithRoles(await this.permissions.rolesWith('MANAGE_PROJECTS'));
    const accounts = await this.notifications.usersWithRoles(await this.permissions.rolesWith('MANAGE_FINANCE'));
    let total = 0;
    const send = async (users: (string | null)[], n: Parameters<NotificationsService['notifyUsers']>[1]) => {
      total += await this.notifications.notifyUsers(users, n);
    };

    // Project starting soon
    for (const p of await this.prisma.project.findMany({
      where: { status: ProjectStatus.PLANNED, startDate: { gte: today, lte: new Date(today.getTime() + s.startingSoonDays * DAY) } },
    })) {
      await send([...managers, p.supervisorId], {
        type: NotificationType.PROJECT_STARTING_SOON, projectId: p.id,
        title: 'Project starting soon', body: `${p.code} ${p.name} starts on ${isoDay(p.startDate!)}.`,
        dedupeKey: `start:${p.id}:${isoDay(p.startDate!)}`,
      });
    }

    // Deadline approaching
    for (const p of await this.prisma.project.findMany({
      where: { status: { in: ACTIVE }, expectedCompletionDate: { gte: today, lte: new Date(today.getTime() + s.deadlineWarningDays * DAY) } },
    })) {
      await send([...managers, p.supervisorId], {
        type: NotificationType.DEADLINE_APPROACHING, projectId: p.id,
        title: 'Deadline approaching', body: `${p.code} ${p.name} is due on ${isoDay(p.expectedCompletionDate!)}.`,
        dedupeKey: `deadline:${p.id}:${isoDay(p.expectedCompletionDate!)}`,
      });
    }

    // Project overdue (weekly reminder)
    for (const p of await this.prisma.project.findMany({ where: { status: { in: ACTIVE }, expectedCompletionDate: { lt: today } } })) {
      const days = Math.round((today.getTime() - startOfDay(p.expectedCompletionDate!).getTime()) / DAY);
      await send([...managers, p.supervisorId], {
        type: NotificationType.PROJECT_OVERDUE, projectId: p.id,
        title: 'Project overdue', body: `${p.code} ${p.name} is ${days} day(s) past its expected completion date.`,
        dedupeKey: `overdue:${p.id}:${weekKey(now)}`,
      });
    }

    // Materials pending: flagged on the project, or undelivered purchases (weekly)
    for (const p of await this.prisma.project.findMany({
      where: { status: { in: ACTIVE }, OR: [{ materialsPending: true }, { purchases: { some: { delivered: false } } }] },
    })) {
      await send([...managers, p.supervisorId], {
        type: NotificationType.MATERIALS_PENDING, projectId: p.id,
        title: 'Materials pending', body: `Materials are still pending for ${p.code} ${p.name}.`,
        dedupeKey: `materials:${p.id}:${weekKey(now)}`,
      });
    }

    // Completion certificate pending
    for (const p of await this.prisma.project.findMany({
      where: { status: ProjectStatus.COMPLETED, attachments: { none: { category: AttachmentCategory.COMPLETION_CERTIFICATE } } },
    })) {
      await send([...managers, p.supervisorId], {
        type: NotificationType.COMPLETION_CERTIFICATE_PENDING, projectId: p.id,
        title: 'Completion certificate pending', body: `Upload the signed completion certificate for ${p.code} ${p.name}.`,
        dedupeKey: `cert:${p.id}:${weekKey(now)}`,
      });
    }

    // Invoice submission pending: completed some days ago with no invoice
    for (const p of await this.prisma.project.findMany({
      where: {
        status: { in: [ProjectStatus.COMPLETED, ProjectStatus.CLOSED] },
        completionDate: { lte: new Date(today.getTime() - s.invoicePendingDays * DAY) },
        invoices: { none: {} },
      },
    })) {
      await send(accounts, {
        type: NotificationType.INVOICE_SUBMISSION_PENDING, projectId: p.id,
        title: 'Invoice submission pending', body: `${p.code} ${p.name} was completed but has no invoice yet.`,
        dedupeKey: `invoice-pending:${p.id}:${weekKey(now)}`,
      });
    }

    // Payment due soon / overdue
    const unpaid = await this.prisma.invoice.findMany({
      where: { paymentStatus: { not: PaymentStatus.RECEIVED }, expectedPaymentDate: { not: null, lte: new Date(today.getTime() + s.paymentDueDays * DAY) } },
    });
    for (const inv of unpaid) {
      const due = startOfDay(inv.expectedPaymentDate!);
      const outstanding = (Number(inv.totalAmount) - Number(inv.amountReceived)).toFixed(2);
      if (due >= today) {
        await send(accounts, {
          type: NotificationType.PAYMENT_DUE, projectId: inv.projectId, invoiceId: inv.id,
          title: 'Payment due', body: `Invoice ${inv.invoiceNumber} (${inv.companyName}) has ${s.currency} ${outstanding} due on ${isoDay(due)}.`,
          dedupeKey: `payment-due:${inv.id}:${isoDay(due)}`,
        });
      } else {
        await send(accounts, {
          type: NotificationType.PAYMENT_OVERDUE, projectId: inv.projectId, invoiceId: inv.id,
          title: 'Payment overdue', body: `Invoice ${inv.invoiceNumber} (${inv.companyName}) is overdue: ${s.currency} ${outstanding} outstanding since ${isoDay(due)}.`,
          dedupeKey: `payment-overdue:${inv.id}:${weekKey(now)}`,
        });
      }
    }

    // Retention payment dates
    for (const p of await this.prisma.project.findMany({
      where: { retentionDueDate: { gte: today, lte: new Date(today.getTime() + s.retentionWarningDays * DAY) }, status: { not: ProjectStatus.ARCHIVED } },
    })) {
      await send([...accounts, ...managers], {
        type: NotificationType.RETENTION_DUE, projectId: p.id,
        title: 'Retention payment date', body: `Retention for ${p.code} ${p.name} is due on ${isoDay(p.retentionDueDate!)}.`,
        dedupeKey: `retention:${p.id}:${isoDay(p.retentionDueDate!)}`,
      });
    }

    // Vehicle papers and staff IDs: reminders when the warning period starts, 7 days and 1 day before,
    // then weekly once expired. A renewed expiry date starts the cycle again.
    const docToday = localToday(now);
    const docUsers = await this.notifications.usersWithRoles(await this.permissions.rolesWith('MANAGE_DOCUMENTS'));
    for (const d of await this.prisma.validityDocument.findMany({
      where: {
        expiryDate: { lte: new Date(docToday.getTime() + s.documentWarningDays * DAY) },
        OR: [{ userId: null }, { user: { active: true } }],
      },
      include: { vehicle: true, user: { select: { name: true } } },
    })) {
      const { status, daysLeft } = documentValidity(d.expiryDate, docToday, s.documentWarningDays);
      const what = `${d.title || DOCUMENT_LABEL[d.type]} of ${d.vehicle ? `${d.vehicle.name} (${d.vehicle.plateNumber})` : d.user?.name}`;
      const day = isoDay(d.expiryDate);
      if (status === 'EXPIRED') {
        await send(docUsers, {
          type: NotificationType.DOCUMENT_EXPIRED,
          title: 'Document expired', body: `${what} expired on ${day}.`,
          dedupeKey: `doc-expired:${d.id}:${day}:${weekKey(docToday)}`,
        });
      } else {
        const stage = daysLeft <= 1 ? '1d' : daysLeft <= 7 ? '7d' : 'soon';
        await send(docUsers, {
          type: NotificationType.DOCUMENT_EXPIRING,
          title: 'Document expiring soon', body: `${what} expires ${daysLeft === 0 ? 'today' : daysLeft === 1 ? 'tomorrow' : `in ${daysLeft} days`} (${day}).`,
          dedupeKey: `doc-expiring:${d.id}:${day}:${stage}`,
        });
      }
    }

    // Archive closed projects automatically
    const toArchive = await this.prisma.project.findMany({
      where: { status: ProjectStatus.CLOSED, closedAt: { lte: new Date(today.getTime() - s.autoArchiveAfterDays * DAY) } },
    });
    for (const p of toArchive) {
      await this.prisma.project.update({ where: { id: p.id }, data: { status: ProjectStatus.ARCHIVED, archivedAt: now } });
      await send(managers, {
        type: NotificationType.PROJECT_ARCHIVED, projectId: p.id,
        title: 'Project archived', body: `${p.code} ${p.name} was archived ${s.autoArchiveAfterDays} days after closing.`,
        dedupeKey: `archived:${p.id}`,
      });
    }

    return total;
  }
}
