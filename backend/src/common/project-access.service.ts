import { ForbiddenException, Injectable, NotFoundException } from '@nestjs/common';
import { Prisma } from '@prisma/client';
import { AuthUser } from './auth.decorators';
import { can } from './permissions';
import { PrismaService } from './prisma.service';

@Injectable()
export class ProjectAccessService {
  constructor(private prisma: PrismaService) {}

  /** May change any project (Manage projects privilege). */
  static isManagement(user: AuthUser) {
    return can(user, 'MANAGE_PROJECTS');
  }

  /** Sees every project, not just the ones they are assigned to. */
  static seesAllProjects(user: AuthUser) {
    return can(user, 'VIEW_ALL_PROJECTS') || can(user, 'MANAGE_PROJECTS');
  }

  static seesFinance(user: AuthUser) {
    return can(user, 'VIEW_FINANCE');
  }

  static recordsSite(user: AuthUser) {
    return can(user, 'RECORD_SITE');
  }

  /** Prisma filter limiting projects to the ones the user may see. */
  visibleProjectsWhere(user: AuthUser): Prisma.ProjectWhereInput {
    if (ProjectAccessService.seesAllProjects(user)) return {};
    return { OR: [{ supervisorId: user.id }, { members: { some: { userId: user.id } } }] };
  }

  /** Throws if the project does not exist or the user cannot access it. */
  async assertAccess(user: AuthUser, projectId: string) {
    const project = await this.prisma.project.findUnique({
      where: { id: projectId },
      select: { id: true, supervisorId: true, status: true, members: { where: { userId: user.id }, select: { userId: true } } },
    });
    if (!project) throw new NotFoundException('Project not found');
    if (ProjectAccessService.seesAllProjects(user)) return project;
    if (project.supervisorId === user.id || project.members.length > 0) return project;
    throw new ForbiddenException('You are not assigned to this project');
  }

  /** Site records: managers on any project; people with "Record site work" on projects they supervise or are assigned to. */
  async assertSiteWrite(user: AuthUser, projectId: string) {
    const project = await this.assertAccess(user, projectId);
    if (ProjectAccessService.isManagement(user)) return project;
    const assigned = project.supervisorId === user.id || project.members.length > 0;
    if (ProjectAccessService.recordsSite(user) && assigned) return project;
    throw new ForbiddenException('Only the project supervisor, an assigned engineer or a project manager can do this');
  }
}
