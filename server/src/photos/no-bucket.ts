// Fitnese runs this Worker without R2 (R2 asks for a payment method even on its free tier). A photo bucket that isn't
// bound reads as an empty bucket: nothing is found, nothing is listed, and an upload is refused instead of crashing.
import { Refusals } from '../gyms/refusals.ts'

const emptyList: R2Objects = { objects: [], truncated: false, delimitedPrefixes: [] }

/** Stands in for an unbound R2 bucket. */
const noBucket = {
  head: async () => null,
  get: async () => null,
  list: async () => emptyList,
  delete: async () => undefined,
  put: async () => {
    throw Refusals.photosUnavailable()
  },
} as unknown as R2Bucket

/** `bucket`, or an empty stand-in when the Worker has no such binding. */
export const orNoBucket = (bucket: R2Bucket | undefined): R2Bucket => bucket ?? noBucket
