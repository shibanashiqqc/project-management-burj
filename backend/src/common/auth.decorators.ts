import { createParamDecorator, ExecutionContext, SetMetadata } from '@nestjs/common';
import { Role } from '@prisma/client';
import type { Permission } from './permissions';

export interface AuthUser {
  id: string;
  email: string;
  role: Role;
  name: string;
  /** Privileges of the user's role, resolved on every request. */
  permissions: Permission[];
}

export const ROLES_KEY = 'roles';
export const Roles = (...roles: Role[]) => SetMetadata(ROLES_KEY, roles);

export const IS_PUBLIC_KEY = 'isPublic';
export const Public = () => SetMetadata(IS_PUBLIC_KEY, true);

export const CurrentUser = createParamDecorator(
  (_data: unknown, ctx: ExecutionContext): AuthUser => ctx.switchToHttp().getRequest().user,
);

/** Roles allowed to sign in to the apps. Employees are staff records only.
 * What each role may do is set by the Main Admin (see permissions.ts). */
export const LOGIN_ROLES: Role[] = [Role.ADMIN, Role.MANAGER, Role.SUPERVISOR, Role.ENGINEER, Role.ACCOUNTS];
