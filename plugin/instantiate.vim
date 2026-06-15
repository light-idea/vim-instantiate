" instantiate.vim
" Author: light-idea

if exists("g:loaded_instantiate")
    finish
endif
let g:loaded_instantiate = 1

let g:INSTANTIATE_NAME = ''
let g:INSTANTIATE_TYPE = ''
let g:INSTANTIATE_GENERICS = []
let g:INSTANTIATE_PORTS = []

""""""""""""""""""""
" Helper Functions "
""""""""""""""""""""

" Compare 2-tuple coordinates (e.g. [3, 5]).

function s:coord_gt(lhs, rhs)
    return a:lhs[0] > a:rhs[0] || (a:lhs[0] == a:rhs[0] && a:lhs[1] > a:rhs[1])
endfunction

function s:coord_gte(lhs, rhs)
    return a:lhs[0] > a:rhs[0] || (a:lhs[0] == a:rhs[0] && a:lhs[1] >= a:rhs[1])
endfunction

function s:coord_lt(lhs, rhs)
    return !s:coord_gte(a:lhs, a:rhs)
endfunction

function s:coord_lte(lhs, rhs)
    return !s:coord_gt(a:lhs, a:rhs)
endfunction

function s:coord_e(lhs, rhs)
    return a:lhs[0] == a:rhs[0] && a:lhs[1] == a:rhs[1]
endfunction

function s:coord_invalid(coord)
    return a:coord[0] < 0 || a:coord[1] < 0
endfunction

" Returns ['string', start_coord, end_coord]
" or ['', [-1, -1], [-1, -1]] if no match
function s:matchNext(lines, pat, start_coord)
    let l:line_idx = a:start_coord[0]
    let l:start_char = match(a:lines[l:line_idx], a:pat, a:start_coord[1])
    while l:start_char < 0
        let l:line_idx += 1
        if l:line_idx >= len(a:lines)
            return ['', [-1, -1], [-1, -1]]
        endif
        let l:start_char = match(a:lines[l:line_idx], a:pat)
    endwhile
    let l:end_char = matchend(a:lines[l:line_idx], a:pat, l:start_char)
    let l:str = matchstr(a:lines[l:line_idx], a:pat, l:start_char)
    return [l:str, [l:line_idx, l:start_char], [l:line_idx, l:end_char]]
endfunction

" Returns ['string', start_coord, end_coord]
" or ['', [-1, -1], [-1, -1]] if no match
function s:matchLast(lines, pat, start_coord, end_coord)
    let l:result = ['', [-1, -1], [-1, -1]]
    let l:next = s:matchNext(a:lines, a:pat, a:start_coord)
    while s:coord_lte(l:next[2], a:end_coord) && !s:coord_invalid(l:next[2])
        let l:result = l:next
        let l:next = s:matchNext(a:lines, a:pat, l:result[2])
    endwhile
    return l:result
endfunction

" coord: coordinates [line, char_idx] of start, end
function s:findBetween(lines, start_coord, marker_pattern, end_coord)
    let l:markers = []
    let l:match = s:matchNext(a:lines, a:marker_pattern, a:start_coord)
    let l:coord = l:match[2]
    while !s:coord_invalid(l:coord) && s:coord_lt(l:coord, a:end_coord)
        let l:markers += [l:match[1]]
        let l:match = s:matchNext(a:lines, a:marker_pattern, l:coord)
        let l:coord = l:match[2]
    endwhile
    return l:markers
endfunction

" Returns coordinate ([line_idx, char_idx]) of the start of close_pattern
" or [-1, -1] if none exist
function s:findPairEnd(lines, open_pattern, close_pattern, start_coord)
    let l:init = s:matchNext(a:lines, a:open_pattern, a:start_coord)
    let l:coord = l:init[2]
    let l:layer = 1
    while l:layer>0
        let l:next_open = s:matchNext(a:lines, a:open_pattern, l:coord)
        let l:next_close = s:matchNext(a:lines, a:close_pattern, l:coord)
        if !s:coord_invalid(l:next_close[2]) && (s:coord_lt(l:next_close[2], l:next_open[2]) || s:coord_invalid(l:next_open[2]))
            let l:coord = l:next_close[2]
            let l:layer -= 1
        elseif !s:coord_invalid(l:next_open[2])
            let l:coord = l:next_open[2]
            let l:layer += 1
        else
            return [-1, -1]
        endif
    endwhile
    return l:next_close[1]
endfunction

function s:getVhdlList(lines, start_coord, end_coord)
    let l:list = []
    let l:coord = a:start_coord
    while 1
        let l:result = s:matchNext(a:lines, '\v<\a\w+>', l:coord)
        let l:coord = l:result[2]
        if s:coord_invalid(l:result[2]) || s:coord_gt(l:result[2], a:end_coord)
            return l:list
        endif
        let l:list += [l:result[0]]
        let l:result = s:matchNext(a:lines, ';', l:coord)
        let l:coord = l:result[2]
        if s:coord_invalid(l:result[2]) || s:coord_gt(l:result[2], a:end_coord)
            return l:list
        endif
    endwhile
endfunction

function s:getVerilogList(lines, start_coord, end_coord)
    let l:list = []
    let l:markers = s:findBetween(a:lines, a:start_coord, '\v,|\=', a:end_coord)
    let l:markers += [a:end_coord]
    let l:s = a:start_coord
    for l:m in l:markers
        if a:lines[l:s[0]][l:s[1]] != '=' " skip between = and ,
            let l:result = s:matchLast(a:lines, '\v<\h[0-9A-Za-z_$]*>', l:s, l:m)
            if l:result[0] != ''
                let l:list += [l:result[0]]
            endif
        endif
        let l:s = l:m
    endfor
    return l:list
endfunction

""""""""""""""""""
" Copy Functions "
""""""""""""""""""

function! s:HdlCopyVhdl()
    let g:INSTANTIATE_NAME = ''
    let g:INSTANTIATE_GENERICS = []
    let g:INSTANTIATE_PORTS = []

    let l:lines = []

    " Find the start of the entity/component declaration
    let l:lnum = line('.')
    let l:line = ''
    while match(l:line, '\v<entity>|<component>')<0
        let l:line = getline(l:lnum)
        let l:line = substitute(l:line, '--.*', '', 'g') " Remove comments
        let l:lines = [l:line] + l:lines
        let l:lnum = l:lnum - 1
        if l:lnum < 0
            echo "Error: Did not find start of entity/component declaration."
            return -1
        endif
    endwhile

    " Find the end of the entity/component declaration
    let l:lnum = line('.')+1
    let l:line = ''
    while match(l:line, '\v<end>')<0
        let l:line = getline(l:lnum)
        let l:line = substitute(l:line, '--.*', '', 'g') " Remove comments
        let l:lines = l:lines + [l:line]
        let l:lnum = l:lnum + 1
        if l:lnum > line('$')+1
            echo "Error: Did not find end of entity/component declaration."
            return -1
        endif
    endwhile

    " Get the component or entity name
    let l:result = s:matchNext(l:lines, '\v<entity>|<component>', [0, 0])
    let g:INSTANTIATE_TYPE = l:result[0]
    let l:result = s:matchNext(l:lines,  '\v<\a\w+>', l:result[2])
    let g:INSTANTIATE_NAME = l:result[0]

    let l:result = s:matchNext(l:lines, '\v<generic>', l:result[2])
    if !s:coord_invalid(l:result[2])
        let l:start = s:matchNext(l:lines, '(', l:result[2])
        let l:end_coord = s:findPairEnd(l:lines, '(', ')', l:result[1])
        let g:INSTANTIATE_GENERICS = s:getVhdlList(l:lines, l:start[1], l:end_coord)
    endif

    let l:result = s:matchNext(l:lines, '\v<port>', l:result[2])
    if !s:coord_invalid(l:result[2])
        let l:start = s:matchNext(l:lines, '(', l:result[2])
        let l:end_coord = s:findPairEnd(l:lines, '(', ')', l:result[1])
        let g:INSTANTIATE_PORTS = s:getVhdlList(l:lines, l:start[1], l:end_coord)
    endif

endfunction

function! s:HdlCopyVerilog()
    let g:INSTANTIATE_NAME = ''
    let g:INSTANTIATE_TYPE = 'component'
    let g:INSTANTIATE_GENERICS = []
    let g:INSTANTIATE_PORTS = []

    let l:lines = []

    " Find the start of the module
    let l:lnum = line('.')
    let l:line = ''
    while match(l:line, '\v<module>')<0
        let l:line = getline(l:lnum)
        let l:line = substitute(l:line, '\v\/\/.*', '', 'g') " Remove single-line comments
        let l:line = substitute(l:line, '\v\/\*.*\*\/', '', 'g') " Remove single-line comments
        let l:lnum = l:lnum - 1
        if l:lnum < 0
            echo "Error: Did not find start of module."
            return -1
        endif
    endwhile

    " Find the end of the module, adding the lines to l:lines and removing all comments
    let l:line = ''
    let l:comment = 0
    while match(l:line, '\v<endmodule>')<0
        if l:lnum > line('$')
            echo "Error: Did not find end of module."
            return -1
        endif
        let l:line = getline(l:lnum)
        if l:comment
            let l:line = substitute(l:line, '\v.*\*\/', '', '') " Remove multi-line comment end
            let l:comment = 0
        endif
        let l:line = substitute(l:line, '\v\/\/.*', '', 'g') " Remove single-line comments
        let l:line = substitute(l:line, '\v\/\*.*\*\/', '', 'g') " Remove single-line comments
        if match(l:line, '\v\/\*')>=0
            let l:line = substitute(l:line, '\v\/\*.*', '', '') " Remove multi-line comment start
            let l:comment = 1
        endif
        let l:lines = l:lines + [l:line]
        let l:lnum = l:lnum + 1
        if l:comment " Remove multi-line comment middle
            while match(getline(l:lnum), '\v\*\/')<0 && l:lnum <= line('$')
                let l:lnum = l:lnum + 1
            endwhile
        endif
    endwhile

    "" Get the module name
    let l:result = s:matchNext(l:lines, '\v<module>', [0, 0])
    let l:result = s:matchNext(l:lines,  '\v<\h[0-9A-Za-z_$]*>', l:result[2])
    let g:INSTANTIATE_NAME = l:result[0]


    let l:coord = l:result[2]
    let l:decl_end = s:matchNext(l:lines, '\v\;', l:coord)
    " TODO: ignore ; in strings

    let g:INSTANTIATE_GENERICS = []
    " Get parameters (Verilog-2001/SystemVerilog)
    let l:result = s:matchNext(l:lines, '\v\#\(', l:coord)
    if !s:coord_invalid(l:result[2]) && s:coord_lt(l:result[2], l:decl_end[1])
        let l:start = s:matchNext(l:lines, '\v\(', l:result[1])
        let l:end_coord = s:findPairEnd(l:lines, '\v\(', '\v\)', l:start[1])
        let g:INSTANTIATE_GENERICS = s:getVerilogList(l:lines, l:start[1], l:end_coord)

        let l:coord = l:end_coord
    endif

    let g:INSTANTIATE_PORTS = []
    " Get ports
    let l:start = s:matchNext(l:lines, '\v\(', l:coord)
    if !s:coord_invalid(l:start[2]) && s:coord_lt(l:start[2], l:decl_end[1])
        let l:end_coord = s:findPairEnd(l:lines, '\v\(', '\v\)', l:start[1])
        let g:INSTANTIATE_PORTS = s:getVerilogList(l:lines, l:start[1], l:end_coord)

        let l:coord = l:end_coord
    endif

    if len(g:INSTANTIATE_GENERICS)==0
        let l:start = s:matchNext(l:lines, '\v<parameter>', l:coord)
        while !s:coord_invalid(l:start[2])
            let l:end = s:matchNext(l:lines, '\v\;', l:start[2])
            let g:INSTANTIATE_GENERICS += s:getVerilogList(l:lines, l:start[1], l:end[2])
            let l:start = s:matchNext(l:lines, '\v<parameter>', l:end[2])
        endwhile
    endif

endfunction

"""""""""""""""""""
" Paste Functions "
"""""""""""""""""""

let g:instantiate_vhdl_label_prefix = ''
let g:instantiate_vhdl_label_postfix = '_u'
let g:instantiate_vhdl_component_unit_prefix = 'component '
let g:instantiate_vhdl_component_unit_postfix = ''
let g:instantiate_vhdl_entity_unit_prefix = 'entity work.'
let g:instantiate_vhdl_entity_unit_postfix = ''
let g:instantiate_vhdl_generic_prefix = 'G_'
let g:instantiate_vhdl_generic_postfix = ''
let g:instantiate_vhdl_port_prefix = 'p_'
let g:instantiate_vhdl_port_postfix = ''

function! s:HdlPasteVhdl()
    if empty(g:INSTANTIATE_NAME) && empty(g:INSTANTIATE_GENERICS) && empty(g:INSTANTIATE_PORTS)
        echo "Could not instantiate: nothing is copied!"
        return
    endif
    let l:lines = []

    let l:labelbase = g:instantiate_vhdl_label_prefix . g:INSTANTIATE_NAME . g:instantiate_vhdl_label_postfix
    let l:label = l:labelbase
    let l:iter = 0
    while search('\v<\V' . l:label . '\v>', 'nw')
        let l:iter = l:iter + 1
        let l:label = l:labelbase . l:iter
    endw
    if g:INSTANTIATE_TYPE=='entity'
        let l:unit = g:instantiate_vhdl_entity_unit_prefix . g:INSTANTIATE_NAME . g:instantiate_vhdl_entity_unit_postfix
    else
        let l:unit = g:instantiate_vhdl_component_unit_prefix . g:INSTANTIATE_NAME . g:instantiate_vhdl_component_unit_postfix
    endif
    let l:generics = []
    for l:generic in g:INSTANTIATE_GENERICS
        let l:generics += [g:instantiate_vhdl_generic_prefix . l:generic . g:instantiate_vhdl_generic_postfix]
    endfor
    let l:ports = []
    for l:port in g:INSTANTIATE_PORTS
        let l:ports += [g:instantiate_vhdl_port_prefix . l:port . g:instantiate_vhdl_port_postfix]
    endfor

    let l:lines += [l:label . ' : ' . l:unit]
    " Generics
    if len(l:generics)>0
        let l:lines += ["\tgeneric map ("]
        " Find longest generic name to align =>
        let l:longest = 0
        for l:generic in g:INSTANTIATE_GENERICS
            if len(l:generic) > l:longest
                let l:longest = len(l:generic)
            endif
        endfor
        " Print generics
        for l:i in range(0, len(g:INSTANTIATE_GENERICS)-1)
            let l:line = "\t\t" . g:INSTANTIATE_GENERICS[l:i] . repeat(' ', l:longest-len(g:INSTANTIATE_GENERICS[l:i])) . ' => ' . l:generics[l:i]
            if l:i!=len(g:INSTANTIATE_GENERICS)-1
                let l:line .= ','
            endif
            let l:lines += [l:line]
        endfor
        " End of map or end of instantiation
        if len(l:ports)>0
            let l:lines += ["\t)"]
        else
            let l:lines += [");"]
        endif
    endif
    " Ports (identical to generics loop)
    if len(l:ports)>0
        let l:lines += ["\tport map ("]
        " Find longest port name to align =>
        let l:longest = 0
        for l:port in g:INSTANTIATE_PORTS
            if len(l:port) > l:longest
                let l:longest = len(l:port)
            endif
        endfor
        " Print ports
        for l:i in range(0, len(g:INSTANTIATE_PORTS)-1)
            let l:line = "\t\t" . g:INSTANTIATE_PORTS[l:i] . repeat(' ', l:longest-len(g:INSTANTIATE_PORTS[l:i])) . ' => ' . l:ports[l:i]
            if l:i!=len(g:INSTANTIATE_PORTS)-1
                let l:line .= ','
            endif
            let l:lines += [l:line]
        endfor
        let l:lines += [");"]
    endif

    " Get indentation
    normal! oi
    let l:shift = indent('.')
    normal! dd
    call cursor(line('.')-1, 0)

    " Use correct indentation
    let l:oldlines = l:lines
    let l:lines = []
    if &expandtab
        " Indent and replace tabs with spaces
        let l:spaces = repeat(' ', &shiftwidth)
        for l:line in l:oldlines
            let l:lines += [repeat(' ', l:shift) . substitute(l:line, '\t', l:spaces, 'g')]
        endfor
    else
        " Indent
        let l:tabs = l:shift / &tabstop
        for l:line in l:oldlines
            let l:lines += [repeat("\t", l:tabs) . l:line]
        endfor
    endif

    call append(line('.'), l:lines)
endfunction

let g:instantiate_verilog_instance_prefix = ''
let g:instantiate_verilog_instance_postfix = '_u'
let g:instantiate_verilog_identifier_prefix = ''
let g:instantiate_verilog_identifier_postfix = ''
let g:instantiate_verilog_parameter_prefix = ''
let g:instantiate_verilog_parameter_postfix = ''
let g:instantiate_verilog_port_prefix = 's_'
let g:instantiate_verilog_port_postfix = ''

function! s:HdlPasteVerilog()
    if empty(g:INSTANTIATE_NAME) && empty(g:INSTANTIATE_GENERICS) && empty(g:INSTANTIATE_PORTS)
        echo "Could not instantiate: nothing is copied!"
        return
    endif
    let l:lines = []

    let l:labelbase = g:instantiate_verilog_instance_prefix . g:INSTANTIATE_NAME . g:instantiate_verilog_instance_postfix
    let l:label = l:labelbase
    let l:iter = 0
    while search('\v<\V' . l:label . '\v>', 'nw')
        let l:iter = l:iter + 1
        let l:label = l:labelbase . l:iter
    endw
    let l:unit = g:instantiate_verilog_identifier_prefix . g:INSTANTIATE_NAME . g:instantiate_verilog_identifier_postfix
    let l:generics = []
    for l:generic in g:INSTANTIATE_GENERICS
        let l:generics += [g:instantiate_verilog_parameter_prefix . l:generic . g:instantiate_verilog_parameter_postfix]
    endfor
    let l:ports = []
    for l:port in g:INSTANTIATE_PORTS
        let l:ports += [g:instantiate_verilog_port_prefix . l:port . g:instantiate_verilog_port_postfix]
    endfor

    if len(l:generics)>0
        let l:lines += [l:unit . ' #(']
    else
        let l:lines += [l:unit . ' ' . l:label . ' (']
    endif
    " Generics
    if len(l:generics)>0
        " Find longest generic name to align (
        let l:longest = 0
        for l:generic in g:INSTANTIATE_GENERICS
            if len(l:generic) > l:longest
                let l:longest = len(l:generic)
            endif
        endfor
        " Print generics
        for l:i in range(0, len(g:INSTANTIATE_GENERICS)-1)
            let l:line = "\t." . g:INSTANTIATE_GENERICS[l:i] . repeat(' ', l:longest-len(g:INSTANTIATE_GENERICS[l:i])) . ' (' . l:generics[l:i] . ')'
            if l:i!=len(g:INSTANTIATE_GENERICS)-1
                let l:line .= ','
            endif
            let l:lines += [l:line]
        endfor
        " End of map or end of instantiation
        if len(l:ports)>0
            let l:lines += [') ' . l:label . ' (']
        else
            let l:lines += [') ' . l:label . ' ();'] " TODO: is this correct
        endif
    endif
    " Ports (identical to generics loop)
    if len(l:ports)>0
        " Find longest port name to align =>
        let l:longest = 0
        for l:port in g:INSTANTIATE_PORTS
            if len(l:port) > l:longest
                let l:longest = len(l:port)
            endif
        endfor
        " Print ports
        for l:i in range(0, len(g:INSTANTIATE_PORTS)-1)
            let l:line = "\t." . g:INSTANTIATE_PORTS[l:i] . repeat(' ', l:longest-len(g:INSTANTIATE_PORTS[l:i])) . ' (' . l:ports[l:i] . ')'
            if l:i!=len(g:INSTANTIATE_PORTS)-1
                let l:line .= ','
            endif
            let l:lines += [l:line]
        endfor
        let l:lines += [");"]
    endif

    " Get indentation
    normal! oi
    let l:shift = indent('.')
    normal! dd
    call cursor(line('.')-1, 0)

    " Use correct indentation
    let l:oldlines = l:lines
    let l:lines = []
    if &expandtab
        " Indent and replace tabs with spaces
        let l:spaces = repeat(' ', &shiftwidth)
        for l:line in l:oldlines
            let l:lines += [repeat(' ', l:shift) . substitute(l:line, '\t', l:spaces, 'g')]
        endfor
    else
        " Indent
        let l:tabs = l:shift / &tabstop
        for l:line in l:oldlines
            let l:lines += [repeat("\t", l:tabs) . l:line]
        endfor
    endif

    call append(line('.'), l:lines)
endfunction

""""""""""""
" Filetype "
""""""""""""

function! s:HdlCopy()
    if match(&filetype, '\cvhdl')>=0
        call s:HdlCopyVhdl()
    elseif match(&filetype, '\cverilog')>=0
        call s:HdlCopyVerilog()
    endif
    echo "Copied " . g:INSTANTIATE_NAME
endfunction

function! s:HdlPaste()
    if match(&filetype, '\cvhdl')>=0
        call s:HdlPasteVhdl()
    elseif match(&filetype, '\cverilog')>=0
        call s:HdlPasteVerilog()
    endif
endfunction

""""""""""""
" Commands "
""""""""""""

if !exists(":Viy")
    command -nargs=0 Viy :call s:HdlCopy()
endif

if !exists(":Vii")
    command -nargs=0 Vii :call s:HdlPaste()
endif

