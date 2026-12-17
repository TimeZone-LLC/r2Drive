import sodium from 'libsodium-wrappers-sumo'
import PocketBase, { BaseAuthStore } from 'pocketbase'
import {S3Client, ListObjectsV2Command, GetObjectCommand, DeleteObjectCommand} from '@aws-sdk/client-s3'
import {Upload} from '@aws-sdk/lib-storage'
import {getSignedUrl} from '@aws-sdk/s3-request-presigner'

import {installDrops, takeDrop, walkEntries} from './drop.js'

installDrops()
const pb = new PocketBase(location.origin, new BaseAuthStore())
const format = 'r2drive-sync-v1'
const b64 = a => sodium.to_base64(a,sodium.base64_variants.ORIGINAL)
const decode = a => sodium.from_base64(a,sodium.base64_variants.ORIGINAL)
let key, salt, revision, connections, client, selected, timer
function activity() {
  if (!key) return
  clearTimeout(timer)
  timer = setTimeout(() => location.reload(), 15*60*1000)
}
for (const event of ['pointerdown','keydown']) window.addEventListener(event,activity)

async function save(next) {
  const nonce=sodium.randombytes_buf(24)
  const cipher=sodium.crypto_aead_xchacha20poly1305_ietf_encrypt(JSON.stringify({connections:next}),format,null,nonce,key)
  const data=new Uint8Array(nonce.length+cipher.length)
  data.set(nonce); data.set(cipher,24)
  const payload=JSON.stringify({format,salt:b64(salt),data:b64(data)})
  await pb.collection('vaults').create({owner:pb.authStore.record.id,revision:revision+1,payload})
  revision++
  connections=next
}
async function login({email,password,phrase,create}) {
  await sodium.ready
  if(phrase.length<12||phrase===password) throw Error()
  if(create) await pb.collection('users').create({email,password,passwordConfirm:password})
  await pb.collection('users').authWithPassword(email,password)
  const row=(await pb.collection('vaults').getList(1,1,{sort:'-revision'})).items[0]
  const doc=row?JSON.parse(row.payload):null
  if(doc&&doc.format!==format)throw Error()
  salt=doc?decode(doc.salt):sodium.randombytes_buf(16)
  const k=sodium.crypto_pwhash(32,phrase,salt,3,67108864,sodium.crypto_pwhash_ALG_ARGON2ID13)
  if(doc){
    const data=decode(doc.data)
    const plain=sodium.crypto_aead_xchacha20poly1305_ietf_decrypt(null,data.slice(24),format,data.slice(0,24),k)
    connections=JSON.parse(sodium.to_string(plain)).connections
  }else connections=[]
  revision=row?.revision??0
  key=k
  if(!doc)await save([])
  activity()
  return profiles()
}
function profiles(){
 return connections.map(({id,name,bucket,provider,readOnly})=>({id,name,bucket,provider,readOnly}))
}
function connect(c) {
  if(!['r2','aws','s3'].includes(c.provider))throw Error()
  const endpoint=c.provider==='r2'?'https://'+c.host+'.r2.cloudflarestorage.com':c.provider==='s3'?c.host:undefined
  if(endpoint && new URL(endpoint).protocol!=='https:' && new URL(endpoint).hostname!=='127.0.0.1')throw Error()
  return new S3Client({region:c.region,endpoint,forcePathStyle:c.provider!=='aws',credentials:{accessKeyId:c.access,secretAccessKey:c.secret,sessionToken:c.token||undefined},requestChecksumCalculation:'WHEN_REQUIRED',responseChecksumValidation:'WHEN_REQUIRED'})
}
async function run(op,arg){
  if(op==='login')return login(arg)
  if(!key)throw Error()
  if(op==='add'){
    const candidate=connect(arg)
    await candidate.send(new ListObjectsV2Command({Bucket:arg.bucket,MaxKeys:1}))
    await save([...connections,arg])
    return profiles()
  }
  if(op==='remove'){
    await save(connections.filter(c=>c.id!==arg.id))
    return profiles()
  }
  const drive=connections.find(c=>c.id===arg.id)
  if(!drive)throw Error()
  if(selected!==drive.id){client?.destroy();client=connect(drive);selected=drive.id}
  const Bucket=drive.bucket
  if(op==='list'){
    const page=await client.send(new ListObjectsV2Command({Bucket,Prefix:arg.path,Delimiter:'/',ContinuationToken:arg.cursor||undefined}))
    return {cursor:page.NextContinuationToken,items:[
      ...(page.CommonPrefixes||[]).map(p=>({path:p.Prefix,folder:true})),
      ...(page.Contents||[]).filter(c=>c.Key!==arg.path).map(c=>({path:c.Key,size:c.Size}))
    ]}
  }
  if(op==='url')return getSignedUrl(client,new GetObjectCommand({Bucket,Key:arg.path}),{expiresIn:900})
  if(drive.readOnly)throw Error()
  if(op==='upload'){
    let uploaded=0, skipped=0
    const existing=new Set(arg.existing)
    const files = arg.drop ? takeDrop() : Array.from(document.querySelector('#files').files)
    for await (const {path,file} of walkEntries(files)){
      activity()
      if(existing.has(arg.path+path)){skipped++;continue}
      const params={Bucket,Key:arg.path+path,Body:file,IfNoneMatch:'*',ContentType:file.type||'application/octet-stream'}
      try {
        await new Upload({client,params,queueSize:3}).done()
        existing.add(params.Key)
        uploaded++
      } catch (error) {
        if(error.$metadata?.httpStatusCode!==412)throw error
        skipped++
      }
    }
    return {uploaded,skipped}
  }
  if(op==='delete'){await client.send(new DeleteObjectCommand({Bucket,Key:arg.path}));return {}}
  throw Error()
}
window.cloud = async (op,args)=>JSON.stringify(await run(op,JSON.parse(args)))
