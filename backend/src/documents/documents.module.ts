import { BadRequestException, Body, Controller, Delete, Get, Injectable, Module, NotFoundException, Param, ParseUUIDPipe, Patch, Post, Res, StreamableFile, UploadedFile, UseInterceptors } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { FileInterceptor } from '@nestjs/platform-express';
import { ApiBearerAuth, ApiConsumes, ApiTags, OmitType, PartialType } from '@nestjs/swagger';
import { Prisma, ValidityDocumentType } from '@prisma/client';
import { IsDateString, IsEnum, IsOptional, IsString, IsUUID, MaxLength, MinLength } from 'class-validator';
import { randomUUID } from 'crypto';
import type { Response } from 'express';
import { createReadStream, promises as fs } from 'fs';
import { extname, join, resolve } from 'path';
import { ALLOWED_MIME, MAX_UPLOAD_BYTES } from '../attachments/attachments.module';
import { RequirePermissions } from '../common/permissions';
import { PrismaService } from '../common/prisma.service';
import { SettingsService } from '../settings/settings.module';
import { documentValidity, localToday, typeFitsOwner } from './validity';

export class CreateVehicleDto {
  @IsString() @MinLength(2) @MaxLength(150) name!: string;
  @IsString() @MinLength(2) @MaxLength(50) plateNumber!: string;
  @IsOptional() @IsUUID() projectId?: string | null;
  @IsOptional() @IsString() @MaxLength(2000) remarks?: string | null;
}
export class UpdateVehicleDto extends PartialType(CreateVehicleDto) {}

export class CreateDocumentDto {
  /** Exactly one of vehicleId and userId. */
  @IsOptional() @IsUUID() vehicleId?: string;
  @IsOptional() @IsUUID() userId?: string;
  @IsEnum(ValidityDocumentType) type!: ValidityDocumentType;
  /** Required when type is OTHER. */
  @IsOptional() @IsString() @MaxLength(150) title?: string | null;
  @IsOptional() @IsString() @MaxLength(100) number?: string | null;
  @IsOptional() @IsDateString() issueDate?: string | null;
  @IsDateString() expiryDate!: string;
  @IsOptional() @IsString() @MaxLength(2000) remarks?: string | null;
}
/** A document stays with its vehicle or person; everything else can be changed. */
export class UpdateDocumentDto extends PartialType(OmitType(CreateDocumentDto, ['vehicleId', 'userId'] as const)) {}

const normalizePlate = (s: string) => s.trim().replace(/\s+/g, ' ').toUpperCase();
/** Keeps the calendar day whether the client sends 2027-01-31 or a full timestamp. */
const toDay = (s: string) => new Date(`${s.slice(0, 10)}T00:00:00.000Z`);

const vehicleInclude = { project: { select: { id: true, code: true, name: true } }, _count: { select: { documents: true } } } satisfies Prisma.VehicleInclude;
const documentInclude = {
  vehicle: { select: { id: true, name: true, plateNumber: true } },
  user: { select: { id: true, name: true, role: true, designation: true } },
} satisfies Prisma.ValidityDocumentInclude;
type DocumentRow = Prisma.ValidityDocumentGetPayload<{ include: typeof documentInclude }>;

@Injectable()
export class DocumentsService {
  private root: string;
  constructor(private prisma: PrismaService, private settings: SettingsService, config: ConfigService) {
    this.root = resolve(config.get<string>('UPLOAD_DIR') ?? './uploads');
  }

  // ---------------------------------------------------------------- vehicles

  vehicles() {
    return this.prisma.vehicle.findMany({ orderBy: { name: 'asc' }, include: vehicleInclude });
  }

  createVehicle(dto: CreateVehicleDto) {
    return this.prisma.vehicle.create({ data: { ...dto, name: dto.name.trim(), plateNumber: normalizePlate(dto.plateNumber) }, include: vehicleInclude });
  }

  updateVehicle(id: string, dto: UpdateVehicleDto) {
    return this.prisma.vehicle.update({
      where: { id },
      data: { ...dto, name: dto.name?.trim(), plateNumber: dto.plateNumber ? normalizePlate(dto.plateNumber) : undefined },
      include: vehicleInclude,
    });
  }

  async removeVehicle(id: string) {
    const files = await this.prisma.validityDocument.findMany({ where: { vehicleId: id, storageKey: { not: null } }, select: { storageKey: true } });
    await this.prisma.vehicle.delete({ where: { id } });
    for (const f of files) await this.deleteFile(f.storageKey);
    return { success: true };
  }

  // --------------------------------------------------------------- documents

  private async present(rows: DocumentRow[]) {
    const { documentWarningDays } = await this.settings.get();
    const today = localToday();
    return rows.map(({ storageKey: _hidden, ...d }) => ({ ...d, ...documentValidity(d.expiryDate, today, documentWarningDays) }));
  }
  private async presentOne(row: DocumentRow) {
    return (await this.present([row]))[0];
  }

  /** Soonest expiry first. People who left (deactivated) are not listed. */
  async list() {
    return this.present(await this.prisma.validityDocument.findMany({
      where: { OR: [{ userId: null }, { user: { active: true } }] },
      orderBy: [{ expiryDate: 'asc' }, { createdAt: 'asc' }],
      include: documentInclude,
    }));
  }

  /** People a document can be added for: names only, no contact details. */
  staff() {
    return this.prisma.user.findMany({ where: { active: true }, orderBy: { name: 'asc' }, select: { id: true, name: true, role: true, designation: true } });
  }

  private check(d: { vehicleId: string | null; type: ValidityDocumentType; title: string | null; issueDate: Date | null; expiryDate: Date }) {
    if (!typeFitsOwner(d.type, d.vehicleId ? 'vehicle' : 'staff')) throw new BadRequestException(d.vehicleId ? 'Choose a vehicle document type' : 'Choose a staff document type');
    if (d.type === ValidityDocumentType.OTHER && !d.title) throw new BadRequestException('Enter the document name');
    if (d.issueDate && d.issueDate > d.expiryDate) throw new BadRequestException('The expiry date must be after the issue date');
  }

  async create(dto: CreateDocumentDto) {
    if (Boolean(dto.vehicleId) === Boolean(dto.userId)) throw new BadRequestException('Choose either a vehicle or a staff member');
    const data = {
      vehicleId: dto.vehicleId ?? null,
      userId: dto.userId ?? null,
      type: dto.type,
      title: dto.title?.trim() || null,
      number: dto.number?.trim() || null,
      issueDate: dto.issueDate ? toDay(dto.issueDate) : null,
      expiryDate: toDay(dto.expiryDate),
      remarks: dto.remarks?.trim() || null,
    };
    this.check(data);
    return this.presentOne(await this.prisma.validityDocument.create({ data, include: documentInclude }));
  }

  async update(id: string, dto: UpdateDocumentDto) {
    const cur = await this.prisma.validityDocument.findUniqueOrThrow({ where: { id } });
    const text = (next: string | null | undefined, old: string | null) => (next === undefined ? old : next?.trim() || null);
    const data = {
      type: dto.type ?? cur.type,
      title: text(dto.title, cur.title),
      number: text(dto.number, cur.number),
      issueDate: dto.issueDate === undefined ? cur.issueDate : dto.issueDate ? toDay(dto.issueDate) : null,
      expiryDate: dto.expiryDate ? toDay(dto.expiryDate) : cur.expiryDate,
      remarks: text(dto.remarks, cur.remarks),
    };
    this.check({ ...data, vehicleId: cur.vehicleId });
    return this.presentOne(await this.prisma.validityDocument.update({ where: { id }, data, include: documentInclude }));
  }

  async remove(id: string) {
    const d = await this.prisma.validityDocument.delete({ where: { id } });
    await this.deleteFile(d.storageKey);
    return { success: true };
  }

  // ------------------------------------------------------------------- scans

  private async deleteFile(storageKey: string | null) {
    if (storageKey) await fs.rm(join(this.root, storageKey), { force: true });
  }

  async setFile(id: string, file?: Express.Multer.File) {
    if (!file) throw new BadRequestException('File is required');
    if (!ALLOWED_MIME.includes(file.mimetype)) throw new BadRequestException(`File type ${file.mimetype} is not allowed`);
    const cur = await this.prisma.validityDocument.findUniqueOrThrow({ where: { id } });
    const storageKey = `validity-documents/${randomUUID()}${extname(file.originalname).toLowerCase().slice(0, 10)}`;
    await fs.mkdir(join(this.root, 'validity-documents'), { recursive: true });
    await fs.writeFile(join(this.root, storageKey), file.buffer);
    const row = await this.prisma.validityDocument.update({
      where: { id },
      data: { fileName: file.originalname, mimeType: file.mimetype, size: file.size, storageKey },
      include: documentInclude,
    });
    await this.deleteFile(cur.storageKey);
    return this.presentOne(row);
  }

  async openFile(id: string) {
    const d = await this.prisma.validityDocument.findUniqueOrThrow({ where: { id } });
    if (!d.storageKey) throw new NotFoundException('No file was added to this document');
    return { name: d.fileName!, mime: d.mimeType!, stream: createReadStream(join(this.root, d.storageKey)) };
  }

  async removeFile(id: string) {
    const cur = await this.prisma.validityDocument.findUniqueOrThrow({ where: { id } });
    const row = await this.prisma.validityDocument.update({ where: { id }, data: { fileName: null, mimeType: null, size: null, storageKey: null }, include: documentInclude });
    await this.deleteFile(cur.storageKey);
    return this.presentOne(row);
  }
}

@ApiTags('vehicles')
@ApiBearerAuth()
@RequirePermissions('MANAGE_DOCUMENTS')
@Controller('vehicles')
export class VehiclesController {
  constructor(private s: DocumentsService) {}
  @Get() list() { return this.s.vehicles(); }
  @Post() create(@Body() dto: CreateVehicleDto) { return this.s.createVehicle(dto); }
  @Patch(':id') update(@Param('id', ParseUUIDPipe) id: string, @Body() dto: UpdateVehicleDto) { return this.s.updateVehicle(id, dto); }
  @Delete(':id') remove(@Param('id', ParseUUIDPipe) id: string) { return this.s.removeVehicle(id); }
}

/** Vehicle papers and staff IDs with their expiry dates. */
@ApiTags('documents')
@ApiBearerAuth()
@RequirePermissions('MANAGE_DOCUMENTS')
@Controller('documents')
export class DocumentsController {
  constructor(private s: DocumentsService) {}
  @Get() list() { return this.s.list(); }
  @Get('staff') staff() { return this.s.staff(); }
  @Post() create(@Body() dto: CreateDocumentDto) { return this.s.create(dto); }
  @Patch(':id') update(@Param('id', ParseUUIDPipe) id: string, @Body() dto: UpdateDocumentDto) { return this.s.update(id, dto); }
  @Delete(':id') remove(@Param('id', ParseUUIDPipe) id: string) { return this.s.remove(id); }

  @Post(':id/file')
  @ApiConsumes('multipart/form-data')
  @UseInterceptors(FileInterceptor('file', { limits: { fileSize: MAX_UPLOAD_BYTES } }))
  setFile(@Param('id', ParseUUIDPipe) id: string, @UploadedFile() file?: Express.Multer.File) { return this.s.setFile(id, file); }

  @Get(':id/file')
  async file(@Param('id', ParseUUIDPipe) id: string, @Res({ passthrough: true }) res: Response) {
    const f = await this.s.openFile(id);
    res.set({ 'Content-Type': f.mime, 'Content-Disposition': `inline; filename="${encodeURIComponent(f.name)}"` });
    return new StreamableFile(f.stream);
  }

  @Delete(':id/file') removeFile(@Param('id', ParseUUIDPipe) id: string) { return this.s.removeFile(id); }
}

@Module({ controllers: [VehiclesController, DocumentsController], providers: [DocumentsService] })
export class DocumentsModule {}
