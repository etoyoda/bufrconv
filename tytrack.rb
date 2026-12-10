#!/usr/bin/ruby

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

  def subset tree
    fc6=find_forecast(tree,6)
    fc12=find_forecast(tree,12)
    [fc6, fc12].compact.each do |fc|
      ft  =fc.assoc('004024')[1]
      lat =fc.assoc('005002')[1]
      lon =fc.assoc('006002')[1]
      pres=fc.assoc('010051')[1]
      vmax=fc.assoc('011012')[1]
      printf("%3dh lat=%5.1f lon=%6.1f p=%5.1fhPa vmax=%4.1fm/s\n",
        ft, lat, lon, pres*0.01, vmax)
    end
  end

  attr_accessor :topic


end

class App

  DEFPATH='/nwp/p0/{incomplete,latest}/w2jma-*.tar'

  def initialize argv
    @bufrdbdir='/nwp/share/bufrconv'
    @tpsel='trajectory'
    @files=[]
    for arg in argv
      case arg
      when /^--topic=/ then @tpsel=$'
      else @files.push arg
      end
    end
    @files.push(DEFPATH) if @files.empty?
    @tpreg=Regexp.new(@tpsel)
    @bufrdb=BufrDB.new(@bufrdbdir)
    @odb=nil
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
          warn "#{ent.name}: #{e.class} #{e.message}"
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
  end

end

App.new(ARGV).run
