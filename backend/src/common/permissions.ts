import { CanActivate, ExecutionContext, ForbiddenException, Global, Injectable, Module, SetMetadata } from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import { Role } from '@prisma/client';
import { PrismaService } from './prisma.service';

/** Privileges the Main Admin can grant to a role. The Main Admin always has all of them. */
export const PERMISSIONS = {
  VIEW_ALL_PROJECTS: 'VIEW_ALL_PROJECTS',
  MANAGE_PROJECTS: 'MANAGE_PROJECTS',
  MANAGE_CLIENTS: 'MANAGE_CLIENTS',
  RECORD_SITE: 'RECORD_SITE',
  VIEW_FINANCE: 'VIEW_FINANCE',
  MANAGE_FINANCE: 'MANAGE_FINANCE',
  MANAGE_DOCUMENTS: 'MANAGE_DOCUMENTS',
} as const;
export type Permission = (typeof PERMISSIONS)[keyof typeof PERMISSIONS];
export const ALL_PERMISSIONS = Object.values(PERMISSIONS) as Permission[];

export const PERMISSION_INFO: Record<Permission, { label: string; description: string }> = {
  VIEW_ALL_PROJECTS: { label: 'See all projects', description: 'Without this, only projects they supervise or are assigned to.' },
  MANAGE_PROJECTS: { label: 'Manage projects', description: 'Create, edit, assign people, plan tasks, close and archive projects. Includes seeing all projects.' },
  MANAGE_CLIENTS: { label: 'Manage clients', description: 'Add and edit client companies.' },
  RECORD_SITE: { label: 'Record site work', description: 'Daily reports, purchases, snags, task updates and site photos on their projects.' },
  VIEW_FINANCE: { label: 'See money', description: 'Contract values, invoices, costs and profit.' },
  MANAGE_FINANCE: { label: 'Manage accounts', description: 'Create invoices, record payments and expenses. Includes seeing money.' },
  MANAGE_DOCUMENTS: { label: 'Vehicle & staff documents', description: 'See and update vehicle papers and staff IDs, and get alerts before they expire.' },
};

/** Roles whose privileges the Main Admin can change. EMPLOYEE cannot sign in, ADMIN has everything. */
export const EDITABLE_ROLES: Role[] = [Role.MANAGER, Role.SUPERVISOR, Role.ENGINEER, Role.ACCOUNTS];

/** Same access as before privileges became editable; Engineer starts like a Site Supervisor. */
export const DEFAULT_ROLE_PERMISSIONS: Record<Role, Permission[]> = {
  ADMIN: ALL_PERMISSIONS,
  MANAGER: ['VIEW_ALL_PROJECTS', 'MANAGE_PROJECTS', 'MANAGE_CLIENTS', 'RECORD_SITE', 'VIEW_FINANCE', 'MANAGE_DOCUMENTS'],
  SUPERVISOR: ['RECORD_SITE'],
  ENGINEER: ['RECORD_SITE'],
  ACCOUNTS: ['VIEW_ALL_PROJECTS', 'VIEW_FINANCE', 'MANAGE_FINANCE'],
  EMPLOYEE: [],
};

/** Adds the privileges another one includes (managing projects needs seeing them, etc.). */
export function withImplied(perms: Iterable<string>): Permission[] {
  const set = new Set([...perms].filter((p): p is Permission => (ALL_PERMISSIONS as string[]).includes(p)));
  if (set.has('MANAGE_PROJECTS')) set.add('VIEW_ALL_PROJECTS');
  if (set.has('MANAGE_FINANCE')) set.add('VIEW_FINANCE');
  return ALL_PERMISSIONS.filter((p) => set.has(p));
}

/** Anything with a role and its resolved privileges (the signed-in user). */
export interface HasPermissions {
  role: Role;
  permissions?: Permission[];
}

export function can(user: HasPermissions | undefined | null, permission: Permission) {
  if (!user) return false;
  if (user.role === Role.ADMIN) return true;
  return (user.permissions ?? DEFAULT_ROLE_PERMISSIONS[user.role] ?? []).includes(permission);
}

/** Reads and saves role privileges, cached in memory (single API process). */
@Injectable()
export class PermissionsService {
  private cache?: Promise<Record<Role, Permission[]>>;
  constructor(private prisma: PrismaService) {}

  private async load(): Promise<Record<Role, Permission[]>> {
    const rows = await this.prisma.rolePermission.findMany();
    const map = Object.fromEntries(Object.values(Role).map((r) => [r, [] as string[]])) as Record<Role, string[]>;
    for (const r of rows) map[r.role].push(r.permission);
    const out = {} as Record<Role, Permission[]>;
    for (const role of Object.values(Role)) out[role] = role === Role.ADMIN ? ALL_PERMISSIONS : withImplied(map[role]);
    return out;
  }

  all() {
    this.cache ??= this.load().catch((e) => {
      this.cache = undefined;
      throw e;
    });
    return this.cache;
  }

  async forRole(role: Role) {
    return (await this.all())[role] ?? [];
  }

  /** Users whose role has the privilege (Main Admin included). */
  async rolesWith(permission: Permission) {
    const all = await this.all();
    return Object.values(Role).filter((r) => all[r].includes(permission));
  }

  async setRole(role: Role, permissions: string[]) {
    const next = withImplied(permissions);
    await this.prisma.$transaction([
      this.prisma.rolePermission.deleteMany({ where: { role } }),
      this.prisma.rolePermission.createMany({ data: next.map((permission) => ({ role, permission })) }),
    ]);
    this.cache = undefined;
    return next;
  }

  async resetDefaults() {
    for (const role of EDITABLE_ROLES) await this.setRole(role, DEFAULT_ROLE_PERMISSIONS[role]);
  }
}

export const PERMISSIONS_KEY = 'permissions';
/** Every listed privilege is required (Main Admin always passes). Class and method lists are combined. */
export const RequirePermissions = (...p: Permission[]) => SetMetadata(PERMISSIONS_KEY, p);

export const ANY_PERMISSIONS_KEY = 'anyPermissions';
/** At least one of the listed privileges is required. */
export const RequireAnyPermission = (...p: Permission[]) => SetMetadata(ANY_PERMISSIONS_KEY, p);

@Injectable()
export class PermissionsGuard implements CanActivate {
  constructor(private reflector: Reflector) {}
  canActivate(context: ExecutionContext): boolean {
    const needed = this.reflector.getAllAndMerge<Permission[]>(PERMISSIONS_KEY, [context.getHandler(), context.getClass()]);
    const anyOf = this.reflector.getAllAndOverride<Permission[]>(ANY_PERMISSIONS_KEY, [context.getHandler(), context.getClass()]);
    if (!needed?.length && !anyOf?.length) return true;
    const user = context.switchToHttp().getRequest().user;
    const ok = (needed ?? []).every((p) => can(user, p)) && (!anyOf?.length || anyOf.some((p) => can(user, p)));
    if (!ok) throw new ForbiddenException('You do not have permission for this action');
    return true;
  }
}

@Global()
@Module({ providers: [PermissionsService], exports: [PermissionsService] })
export class PermissionsModule {}
