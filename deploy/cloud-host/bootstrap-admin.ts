import { PrismaClient } from '@prisma/client';
import argon2 from 'argon2';
const prisma = new PrismaClient();
async function run() {
  const username = process.env.BOOTSTRAP_ADMIN_USERNAME || 'admin';
  const email = process.env.BOOTSTRAP_ADMIN_EMAIL?.trim().toLowerCase();
  const password = process.env.BOOTSTRAP_ADMIN_PASSWORD;
  if (!email || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || !password || password.length < 16 || !/^[a-zA-Z0-9_-]{3,32}$/.test(username)) throw new Error('Invalid bootstrap admin configuration; use a private password of at least 16 characters.');
  const admin = await prisma.role.findUniqueOrThrow({ where: {name:'SUPER_ADMIN'} });
  const participant = await prisma.role.findUniqueOrThrow({ where: {name:'PARTICIPANT'} });
  const existing = await prisma.user.findFirst({where:{OR:[{username},{email}]},include:{roles:true}});
  if (existing) {
    if (existing.username === username && existing.email === email && existing.roles.some(r=>r.roleId===admin.id)) {
      console.log('Bootstrap admin already exists; unchanged.'); return;
    }
    throw new Error('Bootstrap admin conflicts with an existing user; refusing to promote or overwrite.');
  }
  const passwordHash = await argon2.hash(password,{type:argon2.argon2id,memoryCost:65536,timeCost:3,parallelism:1});
  await prisma.user.create({data:{username,email,displayName:username,passwordHash,accountStatus:'ACTIVE',emailVerifiedAt:new Date(),roles:{create:[{roleId:admin.id},{roleId:participant.id}]}}});
  console.log('Bootstrap administrator created. Remove bootstrap variables now.');
}
run().catch(()=>{console.error('Bootstrap administrator failed. Check account fields and database.');process.exitCode=1;}).finally(()=>prisma.$disconnect());
