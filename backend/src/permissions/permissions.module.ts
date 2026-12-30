import { BadRequestException, Body, Controller, Get, HttpCode, Module, Param, ParseEnumPipe, Post, Put } from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import { Role } from '@prisma/client';
import { ArrayUnique, IsArray, IsIn } from 'class-validator';
import { Roles } from '../common/auth.decorators';
import { ALL_PERMISSIONS, DEFAULT_ROLE_PERMISSIONS, EDITABLE_ROLES, Permission, PERMISSION_INFO, PermissionsService } from '../common/permissions';

export class SetRolePermissionsDto {
  @IsArray() @ArrayUnique() @IsIn(ALL_PERMISSIONS, { each: true }) permissions!: Permission[];
}

/** Main Admin: choose what each role may do. */
@ApiTags('permissions')
@ApiBearerAuth()
@Roles(Role.ADMIN)
@Controller('permissions')
export class PermissionsController {
  constructor(private perms: PermissionsService) {}

  private async matrix() {
    const all = await this.perms.all();
    return {
      permissions: ALL_PERMISSIONS.map((key) => ({ key, ...PERMISSION_INFO[key] })),
      roles: EDITABLE_ROLES.map((role) => ({ role, permissions: all[role], defaults: DEFAULT_ROLE_PERMISSIONS[role] })),
    };
  }

  @Get() get() { return this.matrix(); }

  @Put(':role')
  async set(@Param('role', new ParseEnumPipe(Role)) role: Role, @Body() dto: SetRolePermissionsDto) {
    if (!EDITABLE_ROLES.includes(role)) throw new BadRequestException('This role\'s privileges cannot be changed');
    await this.perms.setRole(role, dto.permissions);
    return this.matrix();
  }

  @Post('reset') @HttpCode(200)
  async reset() {
    await this.perms.resetDefaults();
    return this.matrix();
  }
}

@Module({ controllers: [PermissionsController] })
export class PermissionsAdminModule {}
