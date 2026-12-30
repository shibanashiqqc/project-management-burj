import { INestApplication, ValidationPipe } from '@nestjs/common';
import type { NextFunction, Request, Response } from 'express';
import helmet from 'helmet';
import { PrismaExceptionFilter } from './common/prisma-exception.filter';

/** Shared app configuration used by main.ts and the e2e tests. */
export function setupApp(app: INestApplication) {
  // Behind a reverse proxy (Hostinger, nginx, Cloudflare) set TRUST_PROXY=1 so rate limits
  // see each visitor's own IP instead of the proxy's. Leave unset when clients connect directly.
  const trustProxy = process.env.TRUST_PROXY;
  if (trustProxy) {
    app.getHttpAdapter().getInstance().set('trust proxy', /^\d+$/.test(trustProxy) ? Number(trustProxy) : trustProxy === 'true' ? true : trustProxy);
  }
  app.use(helmet());
  // MAINTENANCE_MODE=true (then restart) blocks the apps: every API call answers 503 with
  // MAINTENANCE_MESSAGE, except /api/health so uptime checks still see the server.
  app.use((req: Request, res: Response, next: NextFunction) => {
    if (process.env.MAINTENANCE_MODE?.trim().toLowerCase() !== 'true') return next();
    const path = req.path.replace(/\/+$/, '');
    if (path === '/api/health') return res.json({ status: 'maintenance', maintenance: true, time: new Date().toISOString() });
    res.setHeader('Retry-After', '3600');
    return res.status(503).json({
      statusCode: 503,
      maintenance: true,
      message: process.env.MAINTENANCE_MESSAGE?.trim() || 'The system is under maintenance. Please try again later.',
    });
  });
  app.enableCors({ origin: process.env.CORS_ORIGIN?.split(',') ?? true });
  app.setGlobalPrefix('api', { exclude: [] });
  app.useGlobalPipes(new ValidationPipe({ whitelist: true, forbidNonWhitelisted: true, transform: true }));
  app.useGlobalFilters(new PrismaExceptionFilter());
  return app;
}
