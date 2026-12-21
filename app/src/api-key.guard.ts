import { CanActivate, ExecutionContext, Injectable, UnauthorizedException } from '@nestjs/common';
import { createHash, timingSafeEqual } from 'node:crypto';
import { readFileSync } from 'node:fs';

@Injectable()
export class ApiKeyGuard implements CanActivate {
  private readonly expected: Buffer;
  constructor() {
    const keyFile = process.env.RELEASELAB_API_KEY_FILE;
    const key = keyFile ? readFileSync(keyFile, 'utf8').trim() : process.env.RELEASELAB_API_KEY;
    if (!key || key.length < 16) {
      throw new Error('RELEASELAB_API_KEY or RELEASELAB_API_KEY_FILE must provide at least 16 characters');
    }
    this.expected = createHash('sha256').update(key).digest();
  }

  canActivate(context: ExecutionContext): boolean {
    const supplied: unknown = context.switchToHttp().getRequest().headers['x-api-key'];
    if (typeof supplied !== 'string' || !timingSafeEqual(
      this.expected, createHash('sha256').update(supplied).digest(),
    )) throw new UnauthorizedException('Invalid API key');
    return true;
  }
}
