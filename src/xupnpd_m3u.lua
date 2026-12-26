-- Copyright (C) 2011-2015 Anton Burdinuk
-- clark15b@gmail.com
-- https://tsdemuxer.googlecode.com/svn/trunk/xupnpd

function add_playlists_from_dir(dir_path,playlist,plist)

    local d=util.dir(dir_path)

    if d then
        table.sort(d)
        local tt={}
        for i,j in ipairs(playlist) do
            local path=nil
            if type(j)=='table' then path=j[1] else path=j end
            tt[path]=j
        end

        for i,j in ipairs(d) do
            if string.find(j,'%.m3u$') then
                local fname=dir_path..j
                if not tt[fname] then
                    table.insert(plist,fname)
                    if cfg.debug>0 then print('found unlisted playlist \''..fname..'\'') end
                end
            else
                local subdir_path=dir_path..j..'/'
                add_playlists_from_dir(subdir_path,playlist,plist)
            end
        end
    end
end

function playlist_new_folder(parent,name)
    local child={}
    parent.size=parent.size+1
    child.name=name
    child.objid=parent.objid..'_'..parent.size
    child.parent=parent
    child.size=0
    child.elements={}
    parent.elements[parent.size]=child
    return child
end

function playlist_sort_elements(pls)
    if cfg.sort_files~=true or pls==nil or pls.elements==nil then return end
    table.sort(pls.elements,function(a,b) return string.lower(a.name)<string.lower(b.name) end)
end

-- Media folders: playlist_data keeps only a reference to the folder ('filesystem' and 'dir'),
-- list of files is never stored and is read from disk on every access

file_bookmarks={}       -- bookmarks for files from media folders

function playlist_new_filesystem(path)
    return { ['filesystem']=true, ['name']=string.match(path,'([^/]*)$'), ['dir']=path }
end

-- Position of the file can change between two requests, so object id is made from the name.
-- Links in 'Recent' are renumbered on every playback, only their targets are permanent
function filesystem_get_key(pls,item)
    local s=item.url or item.name

    if pls.key_by_link and item.link then s=item.link end

    return string.sub(util.md5_string_hash(s),1,16)
end

function filesystem_scan(pls)
    local t=m3u.scan(pls.dir)

    if not t then return {} end     -- folder is not available now

    playlist_sort_elements(t)

    for i,j in ipairs(t.elements) do
        j.key=filesystem_get_key(pls,j)
        j.objid=pls.objid..'_'..j.key
        j.parent=pls

        if not j.filesystem then
            j.type=util.getfext(j.url)

            if not mime[j.type] then j.type=cfg.default_mime_type end

            j.bookmark=file_bookmarks[pls.dir..'/'..j.key]
        end
    end

    return t.elements
end

-- any attribute from *.m3u can become a field of the element, but it's always a string
function playlist_is_filesystem(pls)
    return pls.filesystem==true
end

function playlist_is_container(pls)
    return playlist_is_filesystem(pls) or pls.elements~=nil
end

-- list of child elements or nil if it's not a container
function playlist_get_elements(pls)
    if playlist_is_filesystem(pls) then return filesystem_scan(pls) end

    return pls.elements
end

function playlist_get_size(pls)
    if playlist_is_filesystem(pls) then
        local t=m3u.scan(pls.dir)
        return t and t.size or 0
    end

    return pls.size or 0
end

-- last part of object id for child element: key for content of media folders, position for others
function playlist_get_element_id(pls,idx,item)
    if playlist_is_filesystem(pls) then return item.key end

    return idx
end

function playlist_get_element(pls,id)
    if playlist_is_filesystem(pls) then
        for i,j in ipairs(filesystem_scan(pls)) do
            if j.key==id then return j end
        end
        return nil
    end

    return pls.elements and pls.elements[tonumber(id)]
end

function playlist_set_bookmark(pls,pos)
    if pls.parent and playlist_is_filesystem(pls.parent) then
        file_bookmarks[pls.parent.dir..'/'..pls.key]=pos
    else
        pls.bookmark=pos
    end
end

function playlist_attach(parent,pls)
    parent.size=parent.size+1
    pls.objid=parent.objid..'_'..parent.size
    pls.parent=parent
    parent.elements[parent.size]=pls
end

function get_m3u_count(plist)
    local count=0
    for i,j in ipairs(plist) do
        if type(j)=='table' then j=j[1] end
        if string.find(j,'%.m3u$') then count=count+1 end
    end
    return count
end

function reload_playlists()
    playlist_data={}
    playlist_data.name='root'
    playlist_data.objid='0'
    playlist_data.size=0
    playlist_data.elements={}

    local plist=clone_table(playlist)

    add_playlists_from_dir(cfg.playlists_path,playlist,plist)
    if cfg.feeds_path~=cfg.playlists_path then add_playlists_from_dir(cfg.feeds_path,playlist,plist) end

    local pls_folder=playlist_data

    if cfg.group==true and get_m3u_count(plist)>0 then
        pls_folder=playlist_new_folder(playlist_data,'Playlists')
    end

    local groups={}

    for i,j in ipairs(plist) do

        local pls

        if type(j)=='table' then

            if string.find(j[1],'%.m3u$') then pls=m3u.parse(j[1]) else pls=playlist_new_filesystem(j[1]) end

            if pls then
                if j[2] then pls.name=j[2] end
                if j[3] then pls.acl=j[3] end
                if plugins.recent and j[2]==plugins.recent.name then pls.key_by_link=true end
            end
        else
            if string.find(j,'%.m3u$') then pls=m3u.parse(j) else pls=playlist_new_filesystem(j) end
        end

        if pls then
            if playlist_is_filesystem(pls) then
                playlist_attach(playlist_data,pls)
            else
                playlist_attach(pls_folder,pls)
            end

            if cfg.debug>0 then print('playlist \''..pls.name..'\'') end

            if not playlist_is_filesystem(pls) then
                local udpxy=cfg.udpxy_url

                for ii,jj in ipairs(pls.elements) do

                    if udpxy then
                        if string.find(jj.url,'^udp://@') or string.find(jj.url,'^rtp://@') then
                            jj.url=string.format('%s/%s/%s',udpxy,string.sub(jj.url,1,3),string.sub(jj.url,8))
                        end
                    end

                    if not jj.type then
                        if pls.type then
                            jj.type=pls.type
                        else
                            jj.type=util.getfext(jj.url)
                        end
                    end

                    if pls.plugin and not jj.plugin then jj.plugin=pls.plugin end

                    if pls.dlna_extras and not jj.dlna_extras then jj.dlna_extras=pls.dlna_extras end

                    if not mime[jj.type] then jj.type=cfg.default_mime_type end

                    jj.objid=pls.objid..'_'..ii
                    jj.parent=pls
                    if cfg.debug>1 then print('\''..jj.name..'\' '..jj.url..' <'..jj.type..'>') end

                    if cfg.group==true then
                        local group_title=jj['group-title']
                        if group_title then
                            local group=groups[group_title]
                            if not group then
                                group={}
                                group.name=group_title
                                group.elements={}
                                group.size=0
                                group.virtual=true
                                groups[group_title]=group
                            end

                            local element=clone_table(jj)
                            element.parent=group
                            element.objid=nil
                            group.size=group.size+1
                            group.elements[group.size]=element
                        end
                    end
                end
            end
        end
    end

    if cfg.group==true then
        for i,j in pairs(groups) do

            if cfg.debug>0 then print('group \''..j.name..'\'') end

            playlist_attach(playlist_data,j)

            for ii,jj in ipairs(j.elements) do
                jj.objid=j.objid..'_'..ii
            end
        end
    end

end

function find_playlist_object(s)
    if not s then return nil end

    local pls=nil

    for i in string.gmatch(s,'([^_]+)') do
        if not pls then
            if string.find(i,'^%d+$') then pls=playlist_data else return nil end
        else
            pls=playlist_get_element(pls,i)
            if not pls then return nil end
        end
    end
    return pls
end

function rss_merge(new,old,max_num)

    local tt={}

    for i,j in ipairs(old) do tt[j.title]=j end
    for i,j in ipairs(new) do if tt[j.title] then j.link=nil end end

    tt={} local idx=1

    for i,j in ipairs(new) do if idx>max_num then break end if j.link then tt[idx]=j idx=idx+1 end end

    for i,j in ipairs(old) do if idx>max_num then break end tt[idx]=j idx=idx+1 end

    return tt
end

function rss_parse_m3u(path)
    local t={}

    local x=m3u.parse(path)
    if x and x.elements then
        local idx=1
        for i,j in ipairs(x.elements) do
            t[idx]={ ['title']=j.name, ['link']=j.url, ['logo']=j.logo }
            idx=idx+1
        end
    end

    return t
end

function rss_parse_feed(url,logo_regexp)
    local t={}

    local feed_data=http.download(url)

    if not feed_data then return t end

    if not logo_regexp then logo_regexp='url="(.-)"' end

    local x=xml.find('rss/channel',xml.decode(feed_data))

    feed_data=nil

    if x and x['@elements'] then
        local idx=1
        for i,j in ipairs(x['@elements']) do
            if j['@name']=='item' then
                local title=nil if j.title then title=j.title['@value'] end
                local link =nil if j.link then link=j.link['@value'] end
                local logo =nil if j.enclosure then logo=j.enclosure['@attr'] end

                if logo then logo=string.match(logo,logo_regexp) end

                if title and link then
                    t[idx]={ ['title']=title, ['link']=link, ['logo']=logo }
                    idx=idx+1
                end
            end
        end
    end
    return t
end

reload_playlists()
