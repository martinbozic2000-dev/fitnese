import { describe, expect, it } from 'vitest'
import { ApiError } from '../src/http/errors.ts'
import { orNoBucket } from '../src/photos/no-bucket.ts'

// Fitnese deploys without R2: an unbound photo bucket reads as empty and refuses uploads.
describe('an unbound photo bucket', () => {
  const bucket = orNoBucket(undefined)

  it('finds and lists nothing', async () => {
    expect(await bucket.get('a.jpg')).toBeNull()
    expect(await bucket.head('a.jpg')).toBeNull()
    expect((await bucket.list()).objects).toEqual([])
    await expect(bucket.delete('a.jpg')).resolves.toBeUndefined()
  })

  it('refuses an upload with a 422 the app shows', async () => {
    const upload = bucket.put('a.jpg', new Uint8Array([0xff, 0xd8, 0xff]))
    await expect(upload).rejects.toBeInstanceOf(ApiError)
    await expect(upload).rejects.toMatchObject({ status: 422, code: 'photos_unavailable' })
  })
})
