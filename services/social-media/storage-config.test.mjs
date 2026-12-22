import test from 'node:test'
import assert from 'node:assert/strict'
import {socialStorageConfig} from './storage-config.mjs'

const fixtures={SOCIAL_DATABASE_URL:'fixture',SOCIAL_BUCKET:'miau-private',ESTANTE_BUCKET:'miau-private'}
test('existing bucket requires explicit isolation and expected account',()=>{
  assert.throws(()=>socialStorageConfig(fixtures))
  const opts={...fixtures,SOCIAL_REUSE_MIAUBOXD_BUCKET:'true'}
  assert.throws(()=>socialStorageConfig(opts))
  assert.throws(()=>socialStorageConfig({...opts,SOCIAL_EXPECTED_BUCKET_OWNER:'invalid'}))
  const expectedOwner='123456789012'
  assert.deepEqual(socialStorageConfig({...opts,SOCIAL_EXPECTED_BUCKET_OWNER:expectedOwner}),{bucket:'miau-private',expectedOwner})
  assert.throws(()=>socialStorageConfig({...opts,SOCIAL_BUCKET:'miauyomi-backup',SOCIAL_EXPECTED_BUCKET_OWNER:expectedOwner}))
})
test('GIPHY-only needs no AWS configuration',()=>{
  assert.deepEqual(socialStorageConfig({SOCIAL_DATABASE_URL:'fixture'},{giphyOnly:true}),{bucket:undefined,expectedOwner:undefined})
})
