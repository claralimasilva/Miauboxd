// Read only deployment configuration; no credentials or bucket mutations.
export function socialStorageConfig(env, {giphyOnly=false}={}) {
  if(!env.SOCIAL_DATABASE_URL) throw Error('Missing social media database')
  if(giphyOnly) return {bucket:undefined,expectedOwner:undefined}
  const bucket=env.SOCIAL_BUCKET
  const expectedOwner=env.SOCIAL_EXPECTED_BUCKET_OWNER || undefined
  const shared=env.SOCIAL_REUSE_MIAUBOXD_BUCKET==='true'
  if(!bucket || (expectedOwner && !/^\d{12}$/.test(expectedOwner))) {
    throw Error('Invalid social bucket or expected owner')
  }
  if(shared) {
    if(!env.ESTANTE_BUCKET || bucket!==env.ESTANTE_BUCKET || !expectedOwner) {
      throw Error('Shared bucket requires matching Miauboxd bucket and expected owner')
    }
  } else if(bucket===env.ESTANTE_BUCKET) {
    throw Error('Shared Miauboxd bucket must be explicitly enabled')
  }
  return {bucket,expectedOwner}
}
