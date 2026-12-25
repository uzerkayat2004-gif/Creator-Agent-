// Rasterize the app's vector mark for the two native launchers.
const {createCanvas,Path2D}=require('@napi-rs/canvas'),fs=require('fs')
function icon(size) {
 const canvas=createCanvas(size,size), ctx=canvas.getContext('2d')
 ctx.scale(size/256,size/256)
 const shade=ctx.createLinearGradient(55,0,175,266)
 shade.addColorStop(0,'#141a31');shade.addColorStop(.56,'#485987');shade.addColorStop(1,'#edac99')
 ctx.fillStyle=shade;ctx.beginPath();ctx.roundRect(0,0,256,256,61);ctx.fill()
 function glint(x,y,r){
  ctx.save();ctx.translate(x,y);ctx.scale(r/100,r/100)
  ctx.fillStyle='#fff';ctx.fill(new Path2D('M-5 -93 Q0 -108 5 -93 C17 -31 31 -17 93 -5 Q108 0 93 5 C31 17 17 31 5 93 Q0 108 -5 93 C-17 31 -31 17 -93 5 Q-108 0 -93 -5 C-31 -17 -17 -31 -5 -93Z'));ctx.restore()
 }
 glint(113,129,83);glint(180,69,32);glint(177,179,20)
 return canvas.toBuffer('image/png')
}
for(const [folder,n] of Object.entries({mdpi:48,hdpi:72,xhdpi:96,xxhdpi:144,xxxhdpi:192}))fs.writeFileSync('android/app/src/main/res/mipmap-'+folder+'/ic_launcher.png',icon(n))
const pixels=icon(256);const h=Buffer.alloc(22);h[2]=1;h[4]=1;h[10]=1;h[12]=32;h.writeUInt32LE(pixels.length,14);h[18]=22
fs.writeFileSync('windows/runner/resources/app_icon.ico',Buffer.concat([h,pixels]))
