(() => {
 'use strict';
 // Restricted, text-only formatting. No stored HTML is assigned to innerHTML.
 const inline = (value, styles={}, depth=0) => {
   const text=String(value??'');
   if(depth>10)return [{text,...styles}];
   const pattern=/(\*\*([^*]+)\*\*|<u>([\s\S]*?)<\/u>|\*([^*]+)\*)/g;
   const out=[];let start=0,m;
   while((m=pattern.exec(text))){
     if(m.index>start)out.push({text:text.slice(start,m.index),...styles});
     const kind=m[2]!==undefined?'bold':m[3]!==undefined?'underline':'italic';
     out.push(...inline(m[2]??m[3]??m[4],{...styles,[kind]:true},depth+1));start=pattern.lastIndex;
   }
   if(start<text.length)out.push({text:text.slice(start),...styles});
   return out;
 };
 function blocks(value){
   return String(value??'').replace(/\r\n?/g,'\n').split('\n').map(line=>{
     const h=line.match(/^(#{1,3})\s+(.*)$/),bullet=line.match(/^[-*]\s+(.*)$/),number=line.match(/^(\d+\.)\s+(.*)$/);
     return {heading:h?h[1].length:0, runs:inline(h?h[2]:bullet?'• '+bullet[1]:number?number[1]+' '+number[2]:line,h?{bold:true}:{})};
   });
 }
 function render(host,value){
   host.replaceChildren();host.classList.add('loan-agreement-formatted');
   for(const block of blocks(value)){
     const row=document.createElement(block.heading?'h'+Math.min(6,block.heading+2):'div');
     if(!block.runs.length)row.append(document.createElement('br'));
     for(const run of block.runs){
       let el=document.createTextNode(run.text);
       for(const [key,tag] of [['bold','strong'],['italic','em'],['underline','u']])if(run[key]){
         const wrapper=document.createElement(tag);wrapper.append(el);el=wrapper;
       }
       row.append(el);
     }
     host.append(row);
   }
 }
 function plain(value){return blocks(value).map(b=>b.runs.map(r=>r.text).join('')).join('\n');}
 function apply(input,operation){
   const a=input.selectionStart??0,b=input.selectionEnd??a,selected=input.value.slice(a,b);
   let replacement,offset=0;
   const marks={bold:['**','**'],italic:['*','*'],underline:['<u>','</u>']};
   if(marks[operation]){const [left,right]=marks[operation];replacement=left+(selected||'text')+right;offset=left.length;}
   else {const prefix=operation==='heading'?'## ':operation==='numbered'?'1. ':'- ';replacement=(selected||'text').split('\n').map(l=>prefix+l).join('\n');offset=prefix.length;}
   input.setRangeText(replacement,a,b,'end');input.focus();
   if(!selected)input.setSelectionRange(a+offset,a+offset+4);
   input.dispatchEvent(new Event('input',{bubbles:true}));
 }
 function writePdf(pdf,value,y){
   const x=16,max=176;
   for(const b of blocks(value)){
     let cursor=x;const size=b.heading?13:10,step=b.heading?6:5;pdf.setFontSize(size);
     const next=()=>{cursor=x;y+=step;if(y>280){pdf.addPage();y=16;}};
     if(y>280){pdf.addPage();y=16;}
     for(const r of b.runs){
       pdf.setFont('helvetica',r.bold&&r.italic?'bolditalic':r.bold?'bold':r.italic?'italic':'normal');
       for(const word of r.text.match(/\S+\s*|\s+/g)||[]){
         const parts=pdf.splitTextToSize(word,max);
         for(const part of parts){
           const w=pdf.getTextWidth(part);if(cursor>x&&cursor+w>x+max)next();
           pdf.text(part,cursor,y);if(r.underline){pdf.setLineWidth(.2);pdf.line(cursor,y+.8,cursor+w,y+.8);}cursor+=w;
         }
       }
     }
     next();
   }
   pdf.setFont('helvetica','normal');pdf.setFontSize(10);return y;
 }
 window.leogoLoanAgreementFormat={blocks,render,plain,apply,writePdf};
})();