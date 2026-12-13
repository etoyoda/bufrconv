#!/usr/bin/ruby

require 'json'
require 'tarreader'
require '/nwp/bin/bufrdump'

class BufrCheck

  def initialize odb, err, file1
    @hdr,@topic=nil
    @odb,@err=odb,err
  end

  def endreport
  end

  def regbad key
    @err[key]+=1
  end

  def newbufr hdr
    @hdr=hdr
  end

  def endbufr
    @hdr=nil
  end

  def find_forecast tree, hour
    tree.size.times{|i|
      next unless /^031/===tree[i].first
      fcst=tree[i+1]
      return nil if fcst.nil?
      fcst.size.times{|j|
        next unless '004024'===fcst[j][1][0]
        next unless hour===fcst[j][1][1]
        return fcst[j]
      }
    }
    nil
  end

  def getelem tree, desc
    x = tree.assoc(desc)
    x && x[1]
  end

  def subset tree
    return unless @hdr[:cat]==7 # and @hdr[:subcat]==0
    warn "unknown descs #{@hdr.descs}" unless @hdr.descs=='316083'
    tcid=getelem(tree,'001130').strip
    tcname=getelem(tree,'001027').strip
    model=getelem(tree,'001030').strip
    memb=case getelem(tree,'001092')
      when 0, 1 then 'CTRL'
      when 2 then '%03um' % getelem(tree,'001091').to_i
      when 3 then '%03up' % getelem(tree,'001091').to_i
      when 4 then '%03u' % getelem(tree,'001091').to_i
      else 'UNKN'
      end
    y=getelem(tree,'004001')
    m=getelem(tree,'004002')
    d=getelem(tree,'004003')
    h=getelem(tree,'004004')
    n=getelem(tree,'004005')
    btime=Time.gm(y,m,d,h,n)
    fc6=find_forecast(tree,6)
    fc12=find_forecast(tree,12)
    [fc6, fc12].compact.each do |fc|
      ft  =fc.assoc('004024')[1]
      lat =fc.assoc('005002')[1]
      lon =fc.assoc('006002')[1]
      pres=fc.assoc('010051')[1]
      vmax=fc.assoc('011012')[1]
      printf("%03u.%03u %-4s %-4s ", @hdr[:ctr], @hdr[:subctr], model, memb)
      vtime=btime+ft*3600
      printf("%-4s r%s f%03d v%s la%5.1f lo%6.1f p%5.1f w%4.1f\n",
        tcid, 
        btime.strftime('%Y%m%dT%H'),
        ft,
        vtime.strftime('%Y%m%dT%H'),
        lat, lon, pres*0.01, vmax)
      vdateTime=vtime.strftime('%Y-%m-%dT%H:%M:%SZ')
      key=[vdateTime, tcid].join('/')
      if memb=='CTRL' and (model=='GSM' or not @odb.include?(key)) then
        rec={'vtime'=>vdateTime,'model'=>model,'id'=>tcid,'lat'=>lat,'lon'=>lon,
          'pres'=>pres*0.01,'vmax'=>vmax,'name'=>tcname}
        @odb[key]=rec
      end
    end
  end

  attr_accessor :topic

end

class App

  DEFPATH='/nwp/p0/{incomplete,latest}/w2jma-*.tar'

  def initialize argv
    @bufrdbdir='/nwp/share/bufrconv'
    @tpsel='trajectory'
    @ofnam='/dev/stderr'
    @files=[]
    for arg in argv
      case arg
      when /^--topic=/ then @tpsel=$'
      when /^--ofnam=/ then @ofnam=$'
      else @files.push arg
      end
    end
    @files.push(DEFPATH) if @files.empty?
    @tpreg=Regexp.new(@tpsel)
    @bufrdb=BufrDB.new(@bufrdbdir)
    @odb=Hash.new
    @errs=Hash.new(0)
    @dumper=BufrCheck.new(@odb,@errs,File.basename(@files.first.to_s))
  end

  def decode_msg(topic, msg, ofs, bufrlen)
    bmsg=BUFRMsg.new(msg,ofs,bufrlen,0)
    @bufrdb.decode(bmsg,:direct,@dumper)
  end

  def compile_phase2 topic, msg
    if /BUFR/===msg
      ofs=msg.index('BUFR')
      if msg.size < ofs+8
        @errs["truncated BUFR Section 0 - #{topic}"]+=1
        return
      end
      bufrlen=(msg.getbyte(ofs+4)<<16 | msg.getbyte(ofs+5)<<8 |
        msg.getbyte(ofs+6))
      if bufrlen > msg.bytesize-ofs
        @errs["truncated BUFR #{bufrlen} - #{topic}"]+=1
        return
      end
      decode_msg(topic, msg, ofs, bufrlen)
    end
  end

  def readtar tarfnam
    TarReader.open(tarfnam){|tar|
      ient=0
      tar.each_entry{|ent|
        ient+=1
        topic=ent.name # fake
        next unless @tpreg===topic
        msg=ent.read
        if msg.nil?
          @errs["nil tar entry - #{ent.name}"]+=1
          next
        end
        begin
          compile_phase2(topic,msg.b)
        rescue StandardError => e
          @errs["E #{e.class} - #{topic}"]+=1
          warn "#{ent.name}: #{e.class} #{e.message} (#{e.backtrace.first})"
        end
      }
    }
  end

  def compile_phase1
    @files.each{|pat|
      Dir.glob(pat).each{|tarfnam|
        readtar(tarfnam)
      }
    }
  end

  def compile
    compile_phase1
  rescue Interrupt
    warn "Interrupt"
  end

  def run
    compile
    if @ofnam then
      File.open(@ofnam, 'w:UTF-8') {|fp|
        fp.write @odb.to_json
      }
    end
  end

end

App.new(ARGV).run
